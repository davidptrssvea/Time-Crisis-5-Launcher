using System;
using System.IO;
using System.Diagnostics;
class Arcade {
 public static int Main(string[] args) {
    var root=AppDomain.CurrentDomain.BaseDirectory;
    var mode=args.Length==0?"--play":args[0];
    if(mode!="--play" && mode!="--prepare" && mode!="--check")return 2;
    var ps=Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe");
    var start=new ProcessStartInfo(ps,"-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -STA -File tc5.ps1 -Mode "+mode.Substring(2)){UseShellExecute=false,WorkingDirectory=root,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true};
    start.EnvironmentVariables["PSModulePath"]=Path.Combine(Path.GetDirectoryName(ps),"Modules");using(var p=Process.Start(start)){
        var errors=p.StandardError.ReadToEndAsync();
        string line;
        while((line=p.StandardOutput.ReadLine())!=null) Console.WriteLine(line);
        p.WaitForExit();Console.Error.Write(errors.Result);return p.ExitCode;
    }
 }
}
