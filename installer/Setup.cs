using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Threading.Tasks;
using System.Windows.Forms;

internal sealed class Setup : Form
{
    private const string SupportedGame = "B2AC73E07C4A731EB50F4B09AA65269FF2642A3167FEC0455FCFD7EC46BBF173";
    private const string GamePath = @"TC5\Binaries\Win64\TimeCrisisGame-Win64-Shipping.exe";
    private static readonly string[] InputFiles = {
        "DemulShooterX64.exe", "DemulShooter_GUI.exe", "DemulShooterX64.exe.config", "DsCore.dll"
    };

    [STAThread]
    private static int Main(string[] args)
    {
        if (args.Length != 0)
        {
            if ((args.Length != 2 && args.Length != 3) || args[0] != "--install") return 2;
            try { Install(args[1], args.Length == 3 ? args[2] : null); return 0; }
            catch (Exception error) { Console.Error.WriteLine(error.Message); return 1; }
        }

        SetProcessDPIAware();
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);

        using(var form=new Setup())Application.Run(form);
        return 0;
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    Label location;

    static readonly Color ink=ColorTranslator.FromHtml("#101114"), field=ColorTranslator.FromHtml("#2B2D34"),
        panel=ColorTranslator.FromHtml("#1C1D22"), accent=ColorTranslator.FromHtml("#FF6043"),
        bright=ColorTranslator.FromHtml("#FF967B"), muted=ColorTranslator.FromHtml("#C1C3CD");
    TextBox source;
    Button install;
    Label status;
    CheckBox shortcut,portable;
    Panel track,bar;
    string game="";
    bool busy;
    readonly float zoom;
    int S(int x){return (int)Math.Round(x*zoom);}
    Rectangle Box(int x,int y,int w,int h){return new Rectangle(S(x),S(y),S(w),S(h));}
    Font Face(float size,bool bold=false){
        return new Font("Segoe UI",size*zoom,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel);
    }
    Label Caption(string text,int x,int y,int w,int h,int size,Color color,bool bold=false){
        var label=new Label{Text=text,UseMnemonic=false,Bounds=Box(x,y,w,h),ForeColor=color,
            Font=Face(size,bold),BackColor=Color.Transparent,TextAlign=ContentAlignment.MiddleLeft};
        Controls.Add(label);
        return label;
    }
    Button ActionButton(string text,int x,int y,int w,int h,Color bg,EventHandler click){
        var button=new Button{Text=text,FlatStyle=FlatStyle.Flat,Bounds=Box(x,y,w,h),
            ForeColor=bg==accent?ink:Color.White,Font=Face(15,true),BackColor=bg,Cursor=Cursors.Hand};
        button.FlatAppearance.BorderSize=0;
        button.FlatAppearance.MouseOverBackColor=ControlPaint.Light(bg,.18f);
        button.FlatAppearance.MouseDownBackColor=ControlPaint.Light(bg,.3f);
        button.Click+=click;
        Controls.Add(button);
        return button;
    }
    TextBox PathBox(int y,string label){
        var box=new Panel{Bounds=Box(34,y,490,40),BackColor=field};
        var path=new TextBox{BorderStyle=BorderStyle.None,Font=Face(15),ForeColor=Color.White,
            BackColor=field,Bounds=Box(12,9,466,25),AccessibleName=label};
        box.Controls.Add(path);
        Controls.Add(box);
        ActionButton("Browse…",534,y,112,40,field,delegate{
                using(var dialog=new FolderBrowserDialog{Description=label,ShowNewFolderButton=false,
                    SelectedPath=Directory.Exists(path.Text)?path.Text:""}){
                    if(dialog.ShowDialog(this)==DialogResult.OK)path.Text=dialog.SelectedPath;
                }
            CheckSelection();
        });
        foreach(Control target in new Control[]{box,path}){
            target.AllowDrop=true;
            target.DragEnter+=delegate(object sender,DragEventArgs e){
                if(!busy && game=="" && e.Data.GetDataPresent(DataFormats.FileDrop))e.Effect=DragDropEffects.Copy;
            };
            target.DragDrop+=delegate(object sender,DragEventArgs e){
                if(busy || game!="")return;
                var paths=e.Data.GetData(DataFormats.FileDrop) as string[];
                if(paths==null || paths.Length!=1){
                    Report("Drop one file or folder at a time.",true);
                    return;
                }
                string item=paths[0];
                if(File.Exists(item))item=Path.GetDirectoryName(item);
                if(!Directory.Exists(item)){
                    Report(label,true);
                    return;
                }
                path.Text=item;
                CheckSelection();
            };
        }
        path.Leave+=delegate{CheckSelection();};
        path.TextChanged+=delegate{if(!busy && game==""){bar.Width=0;Report("Choose your files, then select Install to verify them.");}};
        return path;
    }
    void Report(string message,bool error=false){
        status.Text=message;
        status.ForeColor=error?Color.FromArgb(255,154,160):muted;
    }
    protected override void OnPaint(PaintEventArgs e){
        base.OnPaint(e);
        var g=e.Graphics;
        g.ScaleTransform(zoom,zoom);
        g.SmoothingMode=System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        using(var fill=new SolidBrush(panel))g.FillRectangle(fill,18,92,644,342);
        using(var line=new Pen(field))g.DrawRectangle(line,18,92,644,342);
        int x=30;
        foreach(Color color in new[]{ColorTranslator.FromHtml("#E8392F"),accent,bright}){
            using(var fill=new SolidBrush(color))g.FillPolygon(fill,new[]{
                new Point(x,30),new Point(x+10,30),new Point(x+22,47),
                new Point(x+10,64),new Point(x,64),new Point(x+12,47)});
            x+=15;
        }
    }
    Setup(){
        using(var g=CreateGraphics())zoom=Math.Min(g.DpiX/96f,Math.Min(
            (Screen.PrimaryScreen.WorkingArea.Height-56)/578f,(Screen.PrimaryScreen.WorkingArea.Width-24)/680f));
        AutoScaleMode=AutoScaleMode.None;
        DoubleBuffered=true;
        StartPosition=FormStartPosition.CenterScreen;
        FormBorderStyle=FormBorderStyle.FixedSingle;
        MaximizeBox=false;
        BackColor=ink;
        ForeColor=Color.White;
        ClientSize=new Size(S(680),S(578));
        Text="Time Crisis 5  ·  Windows Setup";

        Caption("TIME CRISIS 5",96,14,380,39,27,Color.White,true);
        Caption("W I N D O W S    /    S E T U P",98,51,360,22,12,bright,true);
        Caption("Browse or drag into a field",447,31,216,32,14,muted);
        Caption("01    Game files",32,101,500,24,17,Color.White,true);
        Caption("Select the existing folder containing TC5 and Data, or drop the TC5 folder here.",32,127,618,21,14,muted);
        source=PathBox(154,"Choose your game folder");

        Caption("02    Game requirements",32,205,605,24,17,Color.White,true);
        Caption("Use the original Windows game files. No separate BIOS is needed.",32,234,615,24,14,muted);
        Caption("Setup verifies the game and builds the input helper from checked source.",32,260,615,24,14,muted);
        Caption("03    Install location",32,310,605,24,17,Color.White,true);
        Caption("The launcher is installed in your game folder. Replaced files are backed up in Backups.",32,336,615,21,14,muted);
        location=Caption("Choose a game folder above.",34,364,612,40,15,bright);
        location.AutoEllipsis=true;
        source.TextChanged+=delegate{location.Text=source.Text.Trim().Length==0?"Choose a game folder above.":GameFolder(source.Text);};

        shortcut=new CheckBox{Bounds=Box(33,441,290,28),Text="  Create a desktop shortcut",Checked=true,
            Font=Face(14),ForeColor=Color.White};
        Controls.Add(shortcut);
        portable=new CheckBox{Bounds=Box(330,441,325,28),Text="  Portable installation (no shortcuts)",
            Font=Face(14),ForeColor=bright};
        Controls.Add(portable);
        portable.CheckedChanged+=delegate{
            shortcut.Enabled=!portable.Checked;
            Report(portable.Checked?"Move the whole game folder to keep your settings and saves.":"The game will be added to the Start menu.");
        };
        source.TextChanged+=delegate{
            bool existing=IsPortable(source.Text);
            portable.Enabled=!existing;
            if(existing)portable.Checked=true;
        };
        status=Caption("Close Time Crisis 5 before installing. Your game files stay in place.",32,469,616,40,14,muted);
        track=new Panel{Bounds=Box(34,512,612,3),BackColor=field};
        bar=new Panel{BackColor=accent,Bounds=Box(0,0,0,3)};
        track.Controls.Add(bar);
        Controls.Add(track);
        install=ActionButton("Install",462,526,184,40,accent,Start);
        CancelButton=ActionButton("Close",34,526,108,40,field,delegate{Close();});
        AcceptButton=install;
        FormClosing+=delegate(object s,FormClosingEventArgs e){if(busy && e.CloseReason==CloseReason.UserClosing)e.Cancel=true;};
    }

    static bool IsPortable(string text){
        string folder=GameFolder(text);
        return Directory.Exists(folder) && File.Exists(Path.Combine(folder,"tc5-portable.flag"));
    }

    static string GameFolder(string text){
        string path=text.Trim();
        try{
            if(Directory.Exists(path) && !File.Exists(Path.Combine(path,GamePath))){
                var folder=new DirectoryInfo(path);
                if(folder.Name.Equals("TC5",StringComparison.OrdinalIgnoreCase) && folder.Parent!=null &&
                    File.Exists(Path.Combine(folder.Parent.FullName,GamePath)))return folder.Parent.FullName;
            }
        }catch(ArgumentException){}
        catch(IOException){}
        catch(UnauthorizedAccessException){}
        return path;
    }
    void CheckSelection(){
        if(busy || game!="" || source.Text.Trim()=="")return;
        try{
            string folder=GameFolder(source.Text);
            CheckFiles(folder);
            Report("Game files located. Install will verify the game version.");
        }catch(Exception ex){Report(ex.Message,true);}
    }
    async void Start(object sender,EventArgs e){
        if(busy)return;
        if(game!=""){
            try{Process.Start(new ProcessStartInfo(game){WorkingDirectory=Path.GetDirectoryName(game)});Close();}
            catch(Exception ex){Report(ex.Message,true);}
            return;
        }
        try{
            busy=true;
            source.ReadOnly=true;
            foreach(Control c in Controls)if(c is Button||c is CheckBox)c.Enabled=false;
            install.Text="Installing…";
            string folder=GameFolder(source.Text);
            if(String.IsNullOrWhiteSpace(folder))throw new IOException("Choose your existing game folder.");
            folder=Path.GetFullPath(folder);
            Report("Verifying game files and preparing input support. This can take a minute.");
            bar.Width=track.Width/5;
            await Task.Run(()=>Install(folder,null));
            game=Path.Combine(folder,"Play Time Crisis 5.exe");
            if(portable.Checked && !File.Exists(Path.Combine(folder,"tc5-portable.flag")))
                using(File.Create(Path.Combine(folder,"tc5-portable.flag"))){}
            status.Text=portable.Checked ? "Portable installation complete. Open the game from this folder." : CreateShortcuts(game,
                Environment.GetFolderPath(Environment.SpecialFolder.Programs,Environment.SpecialFolderOption.DoNotVerify),
                shortcut.Checked?Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory):null);
            status.ForeColor=bright;
            bar.Width=track.Width;
        }catch(Exception ex){
            bar.Width=0;
            Report(ex.Message,true);
            if(TextRenderer.MeasureText(ex.Message,status.Font,new Size(status.Width,Int32.MaxValue),TextFormatFlags.WordBreak).Height>status.Height)
                MessageBox.Show(this,ex.Message,Text,MessageBoxButtons.OK,MessageBoxIcon.Error);
        }finally{
            busy=false;
            if(game==""){
                source.ReadOnly=false;
                foreach(Control c in Controls)if(c is Button||c is CheckBox)c.Enabled=true;
            }
            ((Button)CancelButton).Enabled=true;
            if(game==""){shortcut.Enabled=!portable.Checked;portable.Enabled=!IsPortable(source.Text);}
            install.Enabled=true;
            install.Text=game==""?"Install":"Launch";
        }
    }
 static void Shortcut(string target,string folder,bool replace){
  if(string.IsNullOrEmpty(folder))throw new IOException("Shortcut folder unavailable.");
  Directory.CreateDirectory(folder);
  var link=Path.Combine(folder,"Time Crisis 5.lnk");
  if(!replace && File.Exists(link))throw new IOException("A desktop shortcut already exists.");
  var obj=Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
  var item=obj.GetType().InvokeMember("CreateShortcut",BindingFlags.InvokeMethod,null,obj,new object[]{link});
  Action<string,string> set=(name,value)=>item.GetType().InvokeMember(name,BindingFlags.SetProperty,null,item,new object[]{value});
  set("TargetPath",target);set("WorkingDirectory",Path.GetDirectoryName(target));set("IconLocation",target+",0");
  item.GetType().InvokeMember("Save",BindingFlags.InvokeMethod,null,item,null);
 }
 static string CreateShortcuts(string target,string programs,string desktop){
  bool menuFailed=false;
  try{Shortcut(target,programs,true);}catch(Exception){menuFailed=true;}
  if(desktop!=null){
   try{Shortcut(target,desktop,false);}
   catch(Exception){
    return menuFailed ? "Installed. Open the game from the installation folder." :
     "Installed. Desktop shortcut unchanged. Use the Start menu.";
   }
  }
  return menuFailed ? "Installed. Start menu shortcut unavailable. Open the installation folder." :
   "Installation complete. Find Time Crisis 5 in the Start menu.";
 }
    private static string Hash(string file)
    {
        using (var sha = SHA256.Create())
        using (var source = File.OpenRead(file))
            return BitConverter.ToString(sha.ComputeHash(source)).Replace("-", "");
    }

    static void CheckFiles(string root){
        if(!File.Exists(Path.Combine(root,GamePath)))
            throw new IOException("Game executable missing. Choose the folder containing TC5 and Data.");
        foreach (string required in new[] {
            @"TC5\Engine\Config\BaseInput.ini", @"TC5\TimeCrisisGame\Config\DefaultEngine.ini",
            @"TC5\TimeCrisisGame\CookedPC\TimeCrisisGame.u"
        })
            if (!File.Exists(Path.Combine(root, required)))
                throw new InvalidOperationException("Missing from your game folder: " + required);
    }

    private static void Install(string location, string inputLocation)
    {
        if (String.IsNullOrWhiteSpace(location)) throw new InvalidOperationException("Choose your existing game folder.");
        string root = Path.GetFullPath(location.Trim());
        CheckFiles(root);
        string exe = Path.Combine(root, GamePath);
        if (!File.Exists(exe) || !String.Equals(Hash(exe), SupportedGame, StringComparison.Ordinal))
            throw new InvalidOperationException("This folder does not contain the supported original Windows executable.");
        var running = Process.GetProcessesByName("TimeCrisisGame-Win64-Shipping");
        try { if (running.Length != 0) throw new InvalidOperationException("Close Time Crisis 5 before installing."); }
        finally { foreach (var process in running) process.Dispose(); }

        if (!String.IsNullOrWhiteSpace(inputLocation))
        {
            InstallFiles(root, Path.GetFullPath(inputLocation.Trim()));
            return;
        }

        string stage = Path.Combine(Path.GetTempPath(), "TC5LauncherSetup-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(stage);
        try { InstallFiles(root, PrepareInputHelper(root, stage)); }
        finally
        {
            try { Directory.Delete(stage, true); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    private static string PrepareInputHelper(string root, string stage)
    {
        string scriptDirectory = Path.Combine(stage, "installer");
        string sourceDirectory = Path.Combine(stage, "Input");
        Directory.CreateDirectory(scriptDirectory);
        Directory.CreateDirectory(sourceDirectory);
        string script = Path.Combine(scriptDirectory, "Build-InputHelper.ps1");
        CopyResource("InputHelperBuildScript", script);
        CopyResource("InputHelperEdits", Path.Combine(scriptDirectory, "input-helper-edits.json"));
        CopyResource("InputHelperCursorResponse", Path.Combine(sourceDirectory, "TC5CursorResponse.cs"));

        string shellDirectory = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0");
        string output = Path.Combine(stage, "BuiltInput");
        var start = new ProcessStartInfo {
            FileName = Path.Combine(shellDirectory, "powershell.exe"),
            Arguments = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File \"" + script + "\" -Output \"" + output + "\"",
            WorkingDirectory = stage, CreateNoWindow = true, UseShellExecute = false,
            RedirectStandardOutput = true, RedirectStandardError = true
        };
        start.EnvironmentVariables["PSModulePath"] = Path.Combine(shellDirectory, "Modules");
        start.EnvironmentVariables["MSBUILDDISABLENODEREUSE"] = "1";
        using (var process = Process.Start(start))
        {
            var stdout = process.StandardOutput.ReadToEndAsync();
            var stderr = process.StandardError.ReadToEndAsync();
            process.WaitForExit();
            if (process.ExitCode == 0) return output;
            string error = "Setup could not prepare the input helper. Check your internet connection and try again.";
            try
            {
                string logs = Path.Combine(root, "Logs");
                Directory.CreateDirectory(logs);
                string log = Path.Combine(logs, "latest-setup.log");
                File.WriteAllText(log, stdout.Result + Environment.NewLine + stderr.Result);
                error += Environment.NewLine + Environment.NewLine + log;
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            throw new InvalidOperationException(error);
        }
    }

    private static void CopyResource(string name, string path)
    {
        using (var source = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using (var destination = File.Create(path))
            source.CopyTo(destination);
    }

    private static void InstallFiles(string root, string input)
    {
        foreach (string name in InputFiles)
            if (!File.Exists(Path.Combine(input, name)))
                throw new InvalidOperationException("Choose the compatible Time Crisis 5 portable input helper folder. Missing: " + name);

        string backupRoot = Path.Combine(root, "Backups", "LauncherSetup-" + DateTime.UtcNow.ToString("yyyyMMdd-HHmmssfff"));
        var installed = new List<KeyValuePair<string, string>>();
        try
        {
            using (var payload = Assembly.GetExecutingAssembly().GetManifestResourceStream("LauncherPayload"))
            using (var archive = new ZipArchive(payload, ZipArchiveMode.Read))
            {
                foreach (var entry in archive.Entries)
                {
                    if (entry.Name.Length == 0) continue;
                    string relative = entry.FullName.Replace('/', Path.DirectorySeparatorChar);
                    string target = SafeTarget(root, relative);
                    if (relative == "openssl.cnf" && File.Exists(target)) continue;
                    using (var source = entry.Open()) WriteFile(source, target, Path.Combine(backupRoot, relative), installed);
                }
            }

            foreach (string name in InputFiles.Concat(new[] { "config.ini" }))
            {
                string source = Path.Combine(input, name);
                string relative = Path.Combine("Input", name);
                string target = SafeTarget(root, relative);
                if (String.Equals(source, target, StringComparison.OrdinalIgnoreCase) || !File.Exists(source)) continue;
                if (name == "config.ini" && File.Exists(target)) continue;
                using (var stream = File.OpenRead(source)) WriteFile(stream, target, Path.Combine(backupRoot, relative), installed);
            }
            string inputConfig = Path.Combine(root, "Input", "config.ini");
            if (!File.Exists(inputConfig))
            {
                byte[] defaults = System.Text.Encoding.ASCII.GetBytes("P1Mode = RAWINPUT\r\nOutputEnabled = False\r\nHookTimeout = 80\r\n");
                using (var stream = new MemoryStream(defaults)) WriteFile(stream, inputConfig, null, installed);
            }
        }
        catch
        {
            foreach (var change in installed.AsEnumerable().Reverse())
            {
                if (change.Value == null) File.Delete(change.Key);
                else File.Copy(change.Value, change.Key, true);
            }
            throw;
        }
    }

    private static string SafeTarget(string root, string relative)
    {
        if (Path.IsPathRooted(relative) || relative.Split(Path.DirectorySeparatorChar).Any(part =>
            String.IsNullOrEmpty(part) || part == "." || part == ".." || part.Contains(":")))
            throw new InvalidDataException("Invalid installer path.");
        return Path.Combine(root, relative);
    }

    private static void WriteFile(Stream source, string target, string backup, List<KeyValuePair<string, string>> installed)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(target));
        string temp = target + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write)) source.CopyTo(stream);
            if (File.Exists(target))
            {
                Directory.CreateDirectory(Path.GetDirectoryName(backup));
                var previous = new FileInfo(target);
                bool wasReadOnly = previous.IsReadOnly;
                if (wasReadOnly) previous.IsReadOnly = false;
                try { File.Replace(temp, target, backup, true); }
                catch
                {
                    if (wasReadOnly && File.Exists(target)) previous.IsReadOnly = true;
                    throw;
                }
                installed.Add(new KeyValuePair<string, string>(target, backup));
                if (wasReadOnly) new FileInfo(backup).IsReadOnly = true;
            }
            else
            {
                File.Move(temp, target);
                installed.Add(new KeyValuePair<string, string>(target, null));
            }
        }
        finally { File.Delete(temp); }
    }
}
