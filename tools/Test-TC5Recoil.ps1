# Run in a fresh Windows PowerShell process. No game, output receiver or gun is used.
$ErrorActionPreference = 'Stop'
$source = Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot '../Input/TC5Recoil.cs')
$checks = @'
namespace TC5LocalCoop
{
    public static class RecoilChecks
    {
        private static long At(int milliseconds)
        {
            return Stopwatch.Frequency * milliseconds / 1000;
        }

        private static void Require(bool ok, string error)
        {
            if (!ok) throw new InvalidOperationException(error);
        }

        private static string Burst(int high, int low, int interval, int count, bool expectAll)
        {
            var train = new RecoilOutput.PulseTrain(high, low);
            int lastEdge = -100, falling = 0;
            for (int ms = 0; ms < count * interval + 200; ms += 2)
            {
                bool shot = ms < count * interval && ms % interval == 0;
                if (!train.Step(At(ms), shot)) continue;
                Require(ms - lastEdge >= (train.Active ? low : high), "Edge too early");
                lastEdge = ms;
                if (!train.Active) falling++;
            }
            Require(!train.Active && falling == train.Pulses, "Missing falling edge");
            Require(train.Shots == count && train.Pulses + train.Skipped == count, "Invalid count");
            Require(expectAll == (train.Pulses == count), "Unexpected pulse loss");
            return high + "/" + low + " ms, input every " + interval + " ms: " +
                train.Pulses + "/" + count + " pulses, skipped=" + train.Skipped + train.Intervals();
        }

        public static string[] Run()
        {
            var a = new RecoilOutput.PulseTrain(30, 15);
            var b = new RecoilOutput.PulseTrain(35, 10);
            Require(a.Step(At(0), true) && b.Step(At(0), true), "First shot");
            Require(!a.Step(At(5), true), "Overlapping shots");
            Require(a.Step(At(30), false) && !a.Active && b.Active, "Independent edges");
            Require(b.Step(At(35), false) && !b.Active, "Second player stop");
            Require(!a.Step(At(250), false) && a.Skipped == 1, "Stale pulse");
            Require(a.Step(At(300), true) && !a.Intervals().Contains("min_ms"), "Burst boundary");
            for (int on = 20; on <= 40; on += 5)
                for (int off = 10; off <= 30; off += 5)
                    Burst(on, off, 100, 40, true);
            return new string[] {
                Burst(30, 30, 50, 80, false),
                Burst(30, 15, 50, 80, true),
                Burst(30, 30, 80, 80, true),
                Burst(30, 15, 80, 80, true),
                Burst(35, 10, 50, 80, true)
            };
        }
    }
}
'@
Add-Type -TypeDefinition ($source + [Environment]::NewLine + $checks)
[TC5LocalCoop.RecoilChecks]::Run()
