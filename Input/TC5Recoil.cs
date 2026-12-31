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
        // The TCP session can precede both game processes. Publish the entire
        // array once so the output thread never sees a half-attached pair.
        private volatile CabinetShots[] cabinets;
        private readonly int players;
        private readonly bool ammoOnly;
        private readonly OutputLog log;
        private readonly object attachment = new object();
        private int connections;
        private int disconnections;
        private int connectionGeneration;

        [DllImport("winmm.dll")]
        private static extern uint timeBeginPeriod(uint period);
        [DllImport("winmm.dll")]
        private static extern uint timeEndPeriod(uint period);

        private sealed class OutputLog
        {
            private readonly Stopwatch clock = Stopwatch.StartNew();
            private readonly object gate = new object();
            private string file;

            public OutputLog(string path)
            {
                if (String.IsNullOrEmpty(path)) return;
                try
                {
                    File.WriteAllText(path, "TC5 v1.0.33 | TCP only. Gun and COM port status unknown.\r\n");
                    file = path;
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }

            public void Write(string text)
            {
                lock (gate)
                {
                    if (file == null) return;
                    try { File.AppendAllText(file, clock.ElapsedMilliseconds + " ms  " + text + "\r\n"); }
                    catch (IOException) { file = null; }
                    catch (UnauthorizedAccessException) { file = null; }
                }
            }
        }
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

        public static RecoilOutput StartTest() { return new RecoilOutput(2, null, true, null); }

        public bool TryTest(int player)
        {
            if (player < 1 || player > 2 || !TestReady) return false;
            return Interlocked.CompareExchange(ref testRequest, player, 0) == 0;
        }

        public RecoilOutput(Process[] games) : this(games == null ? 0 : games.Length, games, false, null) { }

        public static RecoilOutput StartSession(int players, string logPath)
        {
            return new RecoilOutput(players, null, false, logPath);
        }

        public static RecoilOutput StartSession(int players, string logPath, bool ammoOnly)
        {
            return new RecoilOutput(players, null, false, logPath, ammoOnly);
        }

        private RecoilOutput(int playerCount, Process[] games, bool test, string path, bool ammoOnly = false)
        {
            if (playerCount < 1 || playerCount > 2)
                throw new ArgumentException("Recoil output needs one or two players.");
            players = playerCount;
            this.ammoOnly = ammoOnly;
            log = new OutputLog(path);
            log.Write("Shot source=" + (ammoOnly ? "ammo only" : "paired ammo and counter"));
            try
            {
                if (test) testAmmo = new int[] { 99, 99 };
                if (games != null) Attach(games);
                listener.Server.ExclusiveAddressUse = true;
                listener.Start(MaxClients);
                log.Write("Listening 127.0.0.1:8000 players=" + players);
                worker = new Thread(Poll) { IsBackground = true, Name = "Time Crisis 5 recoil output" };
                worker.Start();
            }
            catch (Exception error)
            {
                log.Write("Startup failed: " + error.GetType().Name + " code=" + error.HResult);
                listener.Stop();
                if (cabinets != null) foreach (CabinetShots cabinet in cabinets) cabinet.Dispose();
                throw;
            }
        }

        // Give a running output app time to open its serial devices. TCP cannot
        // acknowledge the physical handshake. No receiver must not block launch.
        public void PrepareLaunch()
        {
            var wait = Stopwatch.StartNew();
            long since = -1;
            int generation = 0;
            while (!stopping && wait.ElapsedMilliseconds < 3000)
            {
                int current = Volatile.Read(ref connectionGeneration);
                if (connected == 0) since = -1;
                else if (since < 0 || current != generation)
                {
                    generation = current;
                    since = wait.ElapsedMilliseconds;
                }
                else if (wait.ElapsedMilliseconds - since >= 500) break;
                Thread.Sleep(20);
            }
            log.Write("Launching game. TCP clients=" + connected + " wait_ms=" + wait.ElapsedMilliseconds);
        }

        public void Attach(Process[] games)
        {
            if (testAmmo != null || games == null || games.Length != players)
                throw new ArgumentException("Unexpected game process count.");
            lock (attachment)
            {
                if (stopping || cabinets != null) throw new InvalidOperationException("Output session unavailable.");
                var next = new CabinetShots[players];
                try
                {
                    for (int i = 0; i < players; i++) next[i] = new CabinetShots(games[i], ammoOnly);
                }
                catch (Exception error)
                {
                    foreach (CabinetShots cabinet in next) if (cabinet != null) cabinet.Dispose();
                    log.Write("Attach failed: " + error.GetType().Name + " code=" + error.HResult);
                    throw;
                }
                log.Write("Game attached players=" + players + " TCP clients=" + connected);
                cabinets = next;
            }
        }

        private void Summary(CabinetShots[] active)
        {
            if (active == null) return;
            for (int i = 0; i < active.Length; i++)
                log.Write("P" + (i + 1) + " " + active[i].Stats());
        }

        private void Poll()
        {
            bool fineTimer = false;
            long checkClients = 0, report = 0;
            try
            {
                while (!stopping)
                {
                    long now = Stopwatch.GetTimestamp();
                    if (testAmmo != null || now >= checkClients)
                    {
                        RemoveDisconnected();
                        connected = clients.Count;
                        checkClients = now + Stopwatch.Frequency / 5;
                    }
                    if (testAmmo != null && Volatile.Read(ref testRequest) != 0) RunTestShot();
                    if (listener.Pending()) AcceptClient();
                    CabinetShots[] active = cabinets;
                    if (active == null) { Thread.Sleep(5); continue; }
                    if (report == 0)
                    {
                        fineTimer = timeBeginPeriod(1) == 0;
                        log.Write("High resolution timer=" + fineTimer);
                    }
                    now = Stopwatch.GetTimestamp();
                    for (int player = 0; player < active.Length; player++)
                    {
                        CabinetShots cabinet = active[player];
                        int ammo = cabinet.Ammo;
                        bool reloading = cabinet.Reloading;
                        cabinet.UpdateAmmo(now);
                        bool edge = cabinet.Update(now);
                        // Deliver simultaneous recoil and ammo changes in one write.
                        string packet = null;
                        if (edge) packet = Signal(player, "CtmRecoil", cabinet.Active ? 1 : 0);
                        if (cabinet.Ammo != ammo) packet += Signal(player, "Ammo", cabinet.Ammo);
                        if (cabinet.Reloading != reloading) packet += Signal(player, "Reload", cabinet.Reloading ? 1 : 0);
                        if (packet != null) Broadcast(packet);
                        if (edge && cabinet.Active && clients.Count > 0) cabinet.Sent++;
                    }
                    if (now >= report)
                    {
                        Summary(active);
                        report = now + Stopwatch.Frequency * 15;
                    }
                    Thread.Sleep(2);
                }
            }
            catch (SocketException error) { log.Write("Socket error=" + error.SocketErrorCode); }
            finally
            {
                if (fineTimer) timeEndPeriod(1);
                lock (attachment)
                {
                    stopping = true;
                    Broadcast((testAmmo == null ? Snapshot(true) : "") + "mame_stop = 1\rmame_start = ___empty\r");
                    Summary(cabinets);
                    log.Write("Stopped connections=" + connections + " lost=" + disconnections + " at_exit=" + clients.Count);
                    connected = 0;
                    foreach (TcpClient client in clients) client.Close();
                    listener.Stop();
                    if (cabinets != null) foreach (CabinetShots cabinet in cabinets) cabinet.Dispose();
                }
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
                RemoveClient(index, "disconnected");
            }
            if (clients.Count == 0) lastTestPlayer = 0;
        }

        private void RemoveClient(int index, string reason)
        {
            clients.RemoveAt(index);
            disconnections++;
            connected = clients.Count;
            log.Write("Client " + reason + " remaining=" + connected);
        }

        private void AcceptClient()
        {
            TcpClient client = listener.AcceptTcpClient();
            RemoveDisconnected();
            if (clients.Count >= MaxClients) { client.Close(); return; }
            client.NoDelay = true;
            client.SendTimeout = 20;
            string start = "mame_stop = 1\rmame_start = tc5\r" + Snapshot(false);
            if (Send(client, Encoding.ASCII.GetBytes(start)))
            {
                clients.Add(client);
                Interlocked.Increment(ref connectionGeneration);
                connected = clients.Count;
                connections++;
                log.Write("Sent mame_start=tc5 clients=" + connected + " game_attached=" + (cabinets != null));
            }
            else log.Write("Client greeting write failed");
        }

        private string Snapshot(bool stoppingSession)
        {
            // A new connection gets current ammo without replaying old pulses.
            var snapshot = new StringBuilder();
            CabinetShots[] active = cabinets;
            for (int player = 0; player < players; player++)
            {
                snapshot.Append(Signal(player, "CtmRecoil", 0));
                snapshot.Append(Signal(player, "Reload", 0));
                snapshot.Append(Signal(player, "Ammo", stoppingSession ? 0 : testAmmo != null ? testAmmo[player] : active == null ? 0 : active[player].Ammo));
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
                if (!Send(clients[index], data)) RemoveClient(index, "write failed");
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

        // HUD ammo and the results counter can report the same rounds on
        // different polls. Keep each unmatched round until its own deadline.
        internal sealed class ShotMatcher
        {
            private readonly Queue<long> deadlines = new Queue<long>(4);
            private bool waitingForAmmo;
            private readonly bool ammoOnly;
            public ShotMatcher(bool ammoOnly = false) { this.ammoOnly = ammoOnly; }

            public void Reset() { deadlines.Clear(); }

            public bool Shot(bool countShot, bool ammoShot, long now)
            {
                // Some weapons report the counter well after the HUD update.
                // With ammo-only selected, never create a second edge from it.
                if (ammoOnly) return ammoShot;
                while (deadlines.Count != 0 && now >= deadlines.Peek()) deadlines.Dequeue();
                if (!countShot && !ammoShot) return false;

                // Only one source can have unmatched rounds. Pair oldest first,
                // even when the next round starts on the same poll.
                if (deadlines.Count != 0 && (waitingForAmmo ? ammoShot : countShot))
                {
                    deadlines.Dequeue();
                    if (waitingForAmmo) ammoShot = false;
                    else countShot = false;
                }
                if (countShot != ammoShot)
                {
                    waitingForAmmo = countShot;
                    deadlines.Enqueue(now + Stopwatch.Frequency * 45 / 1000);
                }
                return countShot || ammoShot;
            }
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
            private readonly ShotMatcher matcher;
            private int counterEdges;

            private long reloadUntil;
            public int Ammo { get; private set; }
            public bool Reloading { get; private set; }
            private IntPtr previousManager;
            private int previousCount;
            private long nextEdge;
            private bool pending;
            private long expires;
            private int shots, pulses, skipped, drops, reloads;
            private long pulseStart, maxPulse;
            public int Sent;
            public string Stats()
            {
                return "rounds=" + drops + " detected=" + shots + " pulses=" + pulses +
                    " sent=" + Sent + " skipped=" + skipped + " reloads=" + reloads +
                    " longest_ms=" + (maxPulse * 1000 / Stopwatch.Frequency) + " counter=" + counterEdges;
            }
            public bool Active { get; private set; }

            public CabinetShots(Process game, bool ammoOnly)
            {
                matcher = new ShotMatcher(ammoOnly);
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
                    if (ammoShot) drops++;
                    spentAmmo = true;
                }
                else if (spentAmmo && ammo > Ammo)
                {
                    // A refill after expenditure includes the transition from an empty magazine.
                    reloads++;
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
                if (manager != previousManager && previousManager != IntPtr.Zero) matcher.Reset();
                if (countShot) counterEdges++;
                previousManager = hasCount && count >= 0 ? manager : IntPtr.Zero;
                previousCount = count;
                // Bound the backlog to one round and discard stale events after
                // stalls. Preserve both the 30 ms high and 30 ms low intervals.
                if (pending && now >= expires) { skipped++; pending = false; }
                if (matcher.Shot(countShot, ammoShot, now))
                {
                    shots++;
                    if (pending) skipped++;
                    pending = true;
                    expires = now + PulseTicks * 3;
                }
                if (now < nextEdge || (!Active && !pending)) return false;
                Active = !Active;
                if (Active) { pending = false; pulses++; pulseStart = now; }
                else maxPulse = Math.Max(maxPulse, now - pulseStart);
                nextEdge = now + PulseTicks;
                return true;
            }

            public void Dispose() { CloseHandle(process); }
        }
    }
}
