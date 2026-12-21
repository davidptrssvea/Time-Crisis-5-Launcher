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
        private static readonly long ReloadTicks = Stopwatch.Frequency * 30 / 1000;
        private readonly int pulseMs, gapMs;
        private readonly bool recoilOnly;
        private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, Port);
        private readonly List<TcpClient> clients = new List<TcpClient>();
        // The TCP session can precede both game processes. Publish the entire
        // array once so the output thread never sees a half-attached pair.
        private volatile CabinetShots[] cabinets;
        private readonly int players;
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
                    File.WriteAllText(path, "TC5 v1.0.28-beta.1 | TCP only. Gun and COM port status unknown.\r\n");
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

        public static RecoilOutput StartTest(int pulseMs, int gapMs, bool recoilOnly)
        {
            return new RecoilOutput(2, null, true, null, pulseMs, gapMs, recoilOnly);
        }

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

        public static RecoilOutput StartSession(int players, string logPath, int pulseMs, int gapMs, bool recoilOnly)
        {
            return new RecoilOutput(players, null, false, logPath, pulseMs, gapMs, recoilOnly);
        }

        private RecoilOutput(int playerCount, Process[] games, bool test, string path,
                             int pulseMs = 30, int gapMs = 15, bool recoilOnly = false)
        {
            if (pulseMs < 20 || pulseMs > 40 || pulseMs % 5 != 0)
                throw new ArgumentOutOfRangeException("pulseMs");
            if (gapMs < 10 || gapMs > 30 || gapMs % 5 != 0)
                throw new ArgumentOutOfRangeException("gapMs");
            this.pulseMs = pulseMs;
            this.gapMs = gapMs;
            this.recoilOnly = recoilOnly;
            if (playerCount < 1 || playerCount > 2)
                throw new ArgumentException("Recoil output needs one or two players.");
            players = playerCount;
            log = new OutputLog(path);
            try
            {
                if (test) testAmmo = new int[] { 99, 99 };
                if (games != null) Attach(games);
                listener.Server.ExclusiveAddressUse = true;
                listener.Start(MaxClients);
                log.Write("Listening 127.0.0.1:8000 players=" + players +
                          " pulse_ms=" + pulseMs + " gap_ms=" + gapMs + " recoil_only=" + recoilOnly);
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
                    for (int i = 0; i < players; i++) next[i] = new CabinetShots(games[i], pulseMs, gapMs);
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
                        if (!recoilOnly && cabinet.Ammo != ammo) packet += Signal(player, "Ammo", cabinet.Ammo);
                        if (!recoilOnly && cabinet.Reloading != reloading) packet += Signal(player, "Reload", cabinet.Reloading ? 1 : 0);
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
                Broadcast(Signal(player, "CtmRecoil", 1) +
                          (recoilOnly ? "" : Signal(player, "Ammo", --testAmmo[player])));
                if (clients.Count > 0) lastTestPlayer = player + 1;
                Thread.Sleep(pulseMs);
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
                if (recoilOnly) continue;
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

        // One independent pulse train per player. Falling edges must always
        // precede the next shot, but need not consume a second full pulse.
        internal sealed class PulseTrain
        {
            private readonly long high, low;
            private long deadline, pulseStart, expires;
            private bool pending;
            public bool Active { get; private set; }
            public int Shots, Pulses, Skipped;
            public long MaxPulse;
            private long minInterval = long.MaxValue, maxInterval, totalInterval;
            private int intervals;

            public PulseTrain(int pulseMs, int gapMs)
            {
                high = Stopwatch.Frequency * pulseMs / 1000;
                low = Stopwatch.Frequency * gapMs / 1000;
            }

            public bool Step(long now, bool shot)
            {
                // Buffer at most one round. Never replay a burst after a stall.
                if (pending && now >= expires) { Skipped++; pending = false; }
                if (shot)
                {
                    Shots++;
                    if (pending) Skipped++;
                    pending = true;
                    expires = now + Stopwatch.Frequency * 90 / 1000;
                }
                if (now < deadline) return false;
                if (Active)
                {
                    Active = false;
                    MaxPulse = Math.Max(MaxPulse, now - pulseStart);
                    deadline = now + low;
                    return true;
                }
                if (!pending) return false;
                long interval = now - pulseStart;
                // Exclude the gap between bursts from the cadence statistics.
                if (Pulses > 0 && interval <= Stopwatch.Frequency / 4)
                {
                    minInterval = Math.Min(minInterval, interval);
                    maxInterval = Math.Max(maxInterval, interval);
                    totalInterval += interval;
                    intervals++;
                }
                pending = false;
                Active = true;
                Pulses++;
                pulseStart = now;
                deadline = now + high;
                return true;
            }

            public string Intervals()
            {
                if (intervals == 0) return " burst_intervals=0";
                return " burst_intervals=" + intervals + " min_ms=" + (minInterval * 1000 / Stopwatch.Frequency) +
                    " avg_ms=" + (totalInterval * 1000 / Stopwatch.Frequency / intervals) +
                    " max_ms=" + (maxInterval * 1000 / Stopwatch.Frequency);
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
            private int drops, reloads;
            private readonly PulseTrain train;
            public int Sent;
            public string Stats()
            {
                return "rounds=" + drops + " detected=" + train.Shots + " pulses=" + train.Pulses +
                    " sent=" + Sent + " skipped=" + train.Skipped + " reloads=" + reloads +
                    " longest_ms=" + (train.MaxPulse * 1000 / Stopwatch.Frequency) + train.Intervals();
            }
            public bool Active { get { return train.Active; } }

            public CabinetShots(Process game, int pulseMs, int gapMs)
            {
                train = new PulseTrain(pulseMs, gapMs);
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
                    reloadUntil = now + ReloadTicks;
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
                return train.Step(now, Shot(countShot, now));
            }

            public void Dispose() { CloseHandle(process); }
        }
    }
}
