using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace TC5LocalCoop
{
    public sealed class RecoilOutput : IDisposable
    {
        private const int Port = 8000;
        private const int MaxClients = 4;
        private static readonly long PulseTicks = Stopwatch.Frequency * 30 / 1000;
        private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, Port);
        private readonly List<TcpClient> clients = new List<TcpClient>();
        private readonly List<CabinetShots> cabinets = new List<CabinetShots>();
        private readonly Thread worker;
        private volatile bool stopping;

        // The launcher test owns the same port and protocol, without opening a game.
        private readonly int[] testAmmo;
        private volatile int connected;
        private int testRequest;
        private long readyAt;
        private volatile int lastTestPlayer;
        public int ConnectedClients { get { return connected; } }
        public int LastTestPlayer { get { return lastTestPlayer; } }
        public bool TestReady
        {
            get
            {
                return testAmmo != null && !stopping && connected == 1 &&
                    Volatile.Read(ref testRequest) == 0 && Stopwatch.GetTimestamp() >= Interlocked.Read(ref readyAt);
            }
        }

        public static RecoilOutput StartTest() { return new RecoilOutput(null, true); }

        public bool TryTest(int player)
        {
            if (player < 1 || player > 2 || !TestReady) return false;
            return Interlocked.CompareExchange(ref testRequest, player, 0) == 0;
        }

        public RecoilOutput(Process[] games) : this(games, false) { }

        private RecoilOutput(Process[] games, bool test)
        {
            if (!test && (games == null || games.Length < 1 || games.Length > 2))
                throw new ArgumentException("Recoil output needs one or two game processes.");

            try
            {
                if (test) testAmmo = new int[] { 99, 99 };
                else foreach (Process game in games) cabinets.Add(new CabinetShots(game));
                listener.Server.ExclusiveAddressUse = true;
                listener.Start(MaxClients);
                worker = new Thread(Poll) { IsBackground = true, Name = "Time Crisis 5 recoil output" };
                worker.Start();
            }
            catch
            {
                listener.Stop();
                foreach (CabinetShots cabinet in cabinets) cabinet.Dispose();
                throw;
            }
        }

        private void Poll()
        {
            try
            {
                while (!stopping)
                {
                    if (testAmmo != null)
                    {
                        RemoveDisconnected();
                        connected = clients.Count;
                        // Never queue a pulse for a later connection.
                        if (Volatile.Read(ref testRequest) != 0) RunTestShot();
                    }
                    if (listener.Pending()) AcceptClient();
                    long now = Stopwatch.GetTimestamp();
                    for (int player = 0; player < cabinets.Count; player++)
                    {
                        CabinetShots cabinet = cabinets[player];
                        int ammo = cabinet.Ammo;
                        bool reloading = cabinet.Reloading;
                        cabinet.UpdateAmmo(now);
                        if (cabinet.Update(now)) Broadcast(Signal(player, "CtmRecoil", cabinet.Active ? 1 : 0));
                        if (cabinet.Ammo != ammo) Broadcast(Signal(player, "Ammo", cabinet.Ammo));
                        if (cabinet.Reloading != reloading) Broadcast(Signal(player, "Reload", cabinet.Reloading ? 1 : 0));
                    }
                    Thread.Sleep(5);
                }
            }
            catch (SocketException error) { Trace.TraceWarning("Time Crisis 5 recoil output: " + error.Message); }
            finally
            {
                stopping = true;
                connected = 0;
                Broadcast((testAmmo == null ? Snapshot(true) : "") + "mame_stop = 1\rmame_start = ___empty\r");
                foreach (TcpClient client in clients) client.Close();
                listener.Stop();
                foreach (CabinetShots cabinet in cabinets) cabinet.Dispose();
            }
        }

        private void RunTestShot()
        {
            int player = Volatile.Read(ref testRequest) - 1;
            if (clients.Count == 1 && !stopping)
            {
                // Simulate one round, including the ammo change used by ammo-based profiles.
                if (testAmmo[player] == 0) testAmmo[player] = 99;
                Broadcast(Signal(player, "CtmRecoil", 1) + Signal(player, "Ammo", --testAmmo[player]));
                if (clients.Count > 0) lastTestPlayer = player + 1;
                Thread.Sleep(30);
                Broadcast(Signal(player, "CtmRecoil", 0));
                Interlocked.Exchange(ref readyAt, Stopwatch.GetTimestamp() + Stopwatch.Frequency / 2);
            }
            Interlocked.Exchange(ref testRequest, 0);
        }

        private void RemoveDisconnected()
        {
            for (int index = clients.Count - 1; index >= 0; index--)
            {
                Socket socket = clients[index].Client;
                try
                {
                    if (!socket.Poll(0, SelectMode.SelectRead) || socket.Available != 0) continue;
                }
                catch (SocketException) { }
                clients[index].Close();
                clients.RemoveAt(index);
            }
            if (clients.Count == 0) lastTestPlayer = 0;
        }

        private void AcceptClient()
        {
            TcpClient client = listener.AcceptTcpClient();
            RemoveDisconnected();
            if (clients.Count >= MaxClients) { client.Close(); return; }
            client.NoDelay = true;
            client.SendTimeout = 20;
            string start = "mame_stop = 1\rmame_start = tc5\r" + Snapshot(false);
            if (Send(client, Encoding.ASCII.GetBytes(start))) clients.Add(client);
        }

        private string Snapshot(bool stoppingSession)
        {
            // A new connection gets current ammo without replaying old pulses.
            var snapshot = new StringBuilder();
            int players = testAmmo == null ? cabinets.Count : testAmmo.Length;
            for (int player = 0; player < players; player++)
            {
                snapshot.Append(Signal(player, "CtmRecoil", 0));
                snapshot.Append(Signal(player, "Reload", 0));
                snapshot.Append(Signal(player, "Ammo", stoppingSession ? 0 : testAmmo != null ? testAmmo[player] : cabinets[player].Ammo));
            }
            return snapshot.ToString();
        }

        private static string Signal(int player, string name, int value)
        {
            return (player == 0 ? "P1_" : "P2_") + name + " = " + value + "\r";
        }

        private void Broadcast(string message)
        {
            byte[] data = Encoding.ASCII.GetBytes(message);
            for (int index = clients.Count - 1; index >= 0; index--)
                if (!Send(clients[index], data)) clients.RemoveAt(index);
        }

        private static bool Send(TcpClient client, byte[] data)
        {
            try
            {
                client.GetStream().Write(data, 0, data.Length);
                return true;
            }
            catch (IOException) { }
            catch (SocketException) { }
            catch (InvalidOperationException) { }
            client.Close();
            return false;
        }

        public void Dispose()
        {
            stopping = true;
            worker.Join();
        }

        private sealed class CabinetShots : IDisposable
        {
            // These offsets refer to the shipping executable checked by the launcher.
            private const int WorldRva = 0x184C088;
            private const int PersistentLevel = 0x80;
            private const int LevelActors = 0x60;
            private const int WorldInfoGame = 0x5D4;
            private const int TotalResultManager = 0x5A8;
            private const int ShootingCount = 0x250;
            private const int EngineRva = 0x185BE18;
            private const int WeaponOffset = 0x118;
            private const int AmmoOffset = 0x170;

            [DllImport("kernel32.dll", SetLastError = true)]
            private static extern IntPtr OpenProcess(uint access, bool inherit, int processId);
            [DllImport("kernel32.dll", SetLastError = true)]
            private static extern bool ReadProcessMemory(IntPtr process, IntPtr address, [Out] byte[] bytes,
                UIntPtr size, out UIntPtr bytesRead);
            [DllImport("kernel32.dll")]
            private static extern bool CloseHandle(IntPtr handle);

            private readonly IntPtr process;
            private readonly IntPtr worldAddress;
            private readonly IntPtr engineAddress;
            private readonly byte[] buffer = new byte[AmmoOffset - WeaponOffset + 4];
            private IntPtr previousHud;
            private int previousWeapon;
            private bool spentAmmo;
            private bool ammoShot;
            private int unmatchedSource;
            private long matchUntil;

            // Both game counters can report the same shot on different polls.
            // Match only opposite sources. Two successive rounds from one source still count.
            private bool Shot(bool countShot, long now)
            {
                if (now >= matchUntil) unmatchedSource = 0;
                if (countShot && ammoShot) { unmatchedSource = 0; return true; }
                int source = countShot ? 1 : ammoShot ? -1 : 0;
                if (source == 0) return false;
                if (unmatchedSource == -source) { unmatchedSource = 0; return false; }
                unmatchedSource = source;
                matchUntil = now + Stopwatch.Frequency * 45 / 1000;
                return true;
            }

            private long reloadUntil;
            public int Ammo { get; private set; }
            public bool Reloading { get; private set; }
            private IntPtr previousManager;
            private int previousCount;
            private long nextEdge;
            private bool pending;
            public bool Active { get; private set; }

            public CabinetShots(Process game)
            {
                IntPtr image = game.MainModule.BaseAddress;
                worldAddress = IntPtr.Add(image, WorldRva);
                engineAddress = IntPtr.Add(image, EngineRva);
                process = OpenProcess(0x10, false, game.Id); // PROCESS_VM_READ
                if (process == IntPtr.Zero)
                    throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            }

            private bool Read(IntPtr address, uint size)
            {
                UIntPtr count;
                return ReadProcessMemory(process, address, buffer, new UIntPtr(size), out count)
                    && count.ToUInt64() == size;
            }

            private IntPtr Pointer(IntPtr parent, int offset)
            {
                return parent != IntPtr.Zero && Read(IntPtr.Add(parent, offset), 8)
                    ? new IntPtr(BitConverter.ToInt64(buffer, 0)) : IntPtr.Zero;
            }

            public void UpdateAmmo(long now)
            {
                ammoShot = false;
                // Read the local player's HUD fields together, including during training.
                IntPtr engine = Pointer(engineAddress, 0);
                IntPtr localPlayer = Pointer(Pointer(engine, 0x1C), 0x08);
                IntPtr controller = Pointer(localPlayer, 0x70);
                IntPtr hud = Pointer(controller, 0x1FC);
                if (hud == IntPtr.Zero || !Read(IntPtr.Add(hud, WeaponOffset), (uint)buffer.Length))
                {
                    previousHud = IntPtr.Zero;
                    Ammo = 0;
                    Reloading = false;
                    return;
                }

                int weapon = buffer[0];
                int ammo = BitConverter.ToInt32(buffer, AmmoOffset - WeaponOffset);
                if (ammo < 0 || ammo > 9999)
                {
                    previousHud = IntPtr.Zero;
                    Ammo = 0;
                    Reloading = false;
                    return;
                }
                if (hud != previousHud || weapon != previousWeapon)
                {
                    spentAmmo = false;
                    reloadUntil = 0;
                }
                else if (ammo < Ammo)
                {
                    // The results counter can stay at zero in co-op. Only use a
                    // single round spent on the same HUD and weapon as evidence.
                    ammoShot = Ammo - ammo == 1;
                    spentAmmo = true;
                }
                else if (spentAmmo && ammo > Ammo)
                {
                    // A refill after expenditure includes the transition from an empty magazine.
                    reloadUntil = now + PulseTicks;
                    spentAmmo = false;
                }
                Reloading = now < reloadUntil;
                previousHud = hud;
                previousWeapon = weapon;
                Ammo = ammo;
            }

            public bool Update(long now)
            {
                IntPtr world = Pointer(worldAddress, 0);
                IntPtr level = Pointer(world, PersistentLevel);
                IntPtr actors = Pointer(level, LevelActors);
                IntPtr game = Pointer(Pointer(actors, 0), WorldInfoGame);
                IntPtr manager = Pointer(game, TotalResultManager);
                bool hasCount = manager != IntPtr.Zero && Read(IntPtr.Add(manager, ShootingCount), 4);
                int count = hasCount ? BitConverter.ToInt32(buffer, 0) : 0;
                bool countShot = hasCount && count >= 0 && manager == previousManager && count - previousCount == 1;
                previousManager = hasCount && count >= 0 ? manager : IntPtr.Zero;
                previousCount = count;
                if (Shot(countShot, now)) pending = true;
                if (now < nextEdge || (!Active && !pending)) return false;
                Active = !Active;
                if (Active) pending = false;
                nextEdge = now + PulseTicks;
                return true;
            }

            public void Dispose() { CloseHandle(process); }
        }
    }
}
