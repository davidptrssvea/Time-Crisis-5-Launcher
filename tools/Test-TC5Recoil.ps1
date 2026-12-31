# Run in a fresh PowerShell process. Exercise only the pure shot matcher.
# No game, output server, receiver or device is needed.
$ErrorActionPreference = 'Stop'
$source = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Input\TC5Recoil.cs') -Raw
$tests = @'
namespace TC5LocalCoop
{
    public static class ShotMatcherTests
    {
        private static bool Step(RecoilOutput.ShotMatcher matcher, int ms, bool count, bool ammo)
        {
            return matcher.Shot(count, ammo, Stopwatch.Frequency * ms / 1000);
        }

        // A = ammo drop, C = counter increment, B = both, - = idle.
        private static void Check(string events, string expected, params int[] times)
        {
            var matcher = new RecoilOutput.ShotMatcher();
            for (int i = 0; i < events.Length; i++)
            {
                bool pulse = Step(matcher, times[i], events[i] == 'C' || events[i] == 'B',
                    events[i] == 'A' || events[i] == 'B');
                if (pulse != (expected[i] == '1'))
                    throw new Exception(events + " failed at " + times[i] + " ms");
            }
        }

        public static void Run()
        {
            Check("AACC", "1100", 100, 130, 135, 165);
            Check("CCAA", "1100", 100, 130, 135, 165);
            Check("ABC", "110", 100, 130, 160);
            Check("CBA", "110", 100, 130, 160);
            Check("AAACCC", "111000", 100, 110, 120, 130, 145, 160);
            Check("AACC", "1101", 100, 130, 150, 165);
            Check("AC", "10", 100, 144);
            Check("CA", "11", 100, 145);
            Check("-BB-", "0110", 0, 100, 200, 300);
            Check("AAA", "111", 0, 100, 200);
            Check("CCC", "111", 0, 100, 200);

            foreach (int rounds in new int[] {1, 1, 11, 13}) {
                foreach (int delay in new int[] {-200, -46, 0, 46, 200}) {
                    var only = new RecoilOutput.ShotMatcher(true);
                    int pulses = 0;
                    for (int i = 0; i < rounds; ++i) {
                        int t = i * 500;
                        if (Step(only, t, delay <= 0, delay >= 0)) pulses++;
                        if (delay != 0 && Step(only, t + Math.Abs(delay), delay > 0, delay < 0)) pulses++;
                    }
                    if (pulses != rounds) throw new Exception("Ammo-only mismatch");
                }
            }
            var p1 = new RecoilOutput.ShotMatcher();
            var p2 = new RecoilOutput.ShotMatcher();
            if (!Step(p1, 100, true, false) || !Step(p2, 100, false, true) ||
                Step(p1, 120, false, true) || Step(p2, 120, true, false))
                throw new Exception("Players must match independently");

            foreach (int period in new int[] { 90, 91, 99, 100, 101, 106, 183, 249 })
            for (int skew = -44; skew <= 44; skew++)
            {
                var matcher = new RecoilOutput.ShotMatcher();
                for (int i = 0; i < 100; ++i)
                {
                    int now = 100 + i * period;
                    if (!Step(matcher, now, skew <= 0, skew >= 0) ||
                        (skew != 0 && Step(matcher, now + Math.Abs(skew), skew > 0, skew < 0)))
                        throw new Exception("Cadence " + period + ", skew " + skew);
                }
            }
        }
    }
}
'@
Add-Type -TypeDefinition ($source + [Environment]::NewLine + $tests)
[TC5LocalCoop.ShotMatcherTests]::Run()
'PASS shot matching, independent players and 71,200 paired rounds'
