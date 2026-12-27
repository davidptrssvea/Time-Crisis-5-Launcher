from pathlib import Path
import base64, hashlib, json, re, sys, zipfile
from zipfile import ZipFile

TITLE = 'Time Crisis 5'
def change(s,a,b):
 if s.count(a)!=1: raise ValueError('Expected exactly one '+a[:70])
 return s.replace(a,b)
blank=bytes.fromhex('89504e470d0a1a0a0000000d4948445200000001000000010802000000907753de0000000c49444154789c63109250030000900051047c7e930000000049454e44ae426082')
def sha(x): return hashlib.sha256(x).hexdigest()

PAN=r"""        $panFile=Join-Path $dir 'launcher.png'
        if([IO.File]::Exists($panFile) -or ('SveaLocal.Hero' -as [type])){
            if(!('SveaLocal.Hero' -as [type])){
                Add-Type -ReferencedAssemblies 'WindowsBase','PresentationCore','PresentationFramework','System.Xaml','System.Core' -TypeDefinition @'
using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Security.Cryptography;
using System.Globalization;
using System.Runtime.CompilerServices;
namespace SveaLocal {
 public sealed class Hero {
  static readonly ConditionalWeakTable<FrameworkElement,Hero> attached=new ConditionalWeakTable<FrameworkElement,Hero>();
  readonly FrameworkElement surface;
  readonly Border art;
  readonly double width,height;
  string file;
  ImageBrush brush;
  double z=1,x=.5,y=.5,bw,bh,oz,ox,oy;
  Point start;
  bool active;
  static double Clamp(double v,double lo,double hi){return Math.Max(lo,Math.Min(hi,v));}
  public static Hero Attach(Image shot,string path){
    var grid=(Grid)shot.Parent;
    var obj=attached.GetValue(shot,delegate(FrameworkElement el){
       var layer=new Border{IsHitTestVisible=false};
       grid.Children.Insert(1,layer);
       return new Hero(grid,layer,grid.Width,grid.Height);
    });
    obj.Load(shot.Source as BitmapSource,path);
    shot.Opacity=obj.brush==null?1:0;
    return obj;
  }
  public Hero(FrameworkElement input,Border layer,double w,double h){
    surface=input;art=layer;width=w;height=h;
    surface.MouseLeftButtonDown+=delegate(object s,MouseButtonEventArgs e){
       Point pt=e.GetPosition(surface);
       if(brush==null||pt.X<width*.35||!surface.CaptureMouse())return;
       Begin(pt);e.Handled=true;
    };
    surface.MouseMove+=delegate(object s,MouseEventArgs e){
       if(active){Drag(e.GetPosition(surface));e.Handled=true;}
    };
    surface.MouseLeftButtonUp+=delegate(object s,MouseButtonEventArgs e){
       if(!active)return;
       Drag(e.GetPosition(surface));End();surface.ReleaseMouseCapture();e.Handled=true;
    };
    surface.LostMouseCapture+=delegate{if(active)End();};
    surface.MouseWheel+=delegate(object s,MouseWheelEventArgs e){
       Point pt=e.GetPosition(surface);
       if(brush==null||active||pt.X<width*.35)return;
       Zoom(pt,e.Delta);e.Handled=true;
    };
  }
  public void Load(BitmapSource image,string path){
    active=false;brush=null;file=null;z=1;x=y=.5;
    art.Background=null;
    if(image==null||!File.Exists(path))return;
    try{
       string hash;
       using(var f=File.OpenRead(path))using(var sha=SHA256.Create())hash=BitConverter.ToString(sha.ComputeHash(f)).Replace("-","");
       file=Path.Combine(Path.GetDirectoryName(path),"LauncherPositions",hash+".txt");
       if(File.Exists(file)){
          string[] data=File.ReadAllText(file).Split(' ');
          double a,b,c;
          if(data.Length==3&&Num(data[0],out a)&&Num(data[1],out b)&&Num(data[2],out c)&&a>=1&&a<=4&&b>=0&&b<=1&&c>=0&&c<=1){z=a;x=b;y=c;}
       }
    }catch(IOException){}catch(UnauthorizedAccessException){}
    double ratio=width/height*image.PixelHeight/image.PixelWidth;
    bw=Math.Min(1,ratio);bh=Math.Min(1,1/ratio);
    brush=new ImageBrush(image){Stretch=Stretch.Fill,ViewboxUnits=BrushMappingMode.RelativeToBoundingBox};
    art.Background=brush;
    Draw();
  }
  static bool Num(string val,out double number){return double.TryParse(val,NumberStyles.Float,CultureInfo.InvariantCulture,out number);}
  void Draw(){
    double w=bw/z,h=bh/z;
    x=Clamp(x,w/2,1-w/2);y=Clamp(y,h/2,1-h/2);
    brush.Viewbox=new Rect(x-w/2,y-h/2,w,h);
  }
  public Rect Frame{get{return brush.Viewbox;}}
  public void Begin(Point p){active=true;start=p;ox=x;oy=y;oz=z;surface.Cursor=Cursors.SizeAll;}
  static double Required(double source,double dest,double span){
    return span*Math.Max(dest/source,(1-dest)/(1-source));
  }
  public void Drag(Point p){
    double dx=(p.X-start.X)/width,dy=(p.Y-start.Y)/height;
    if(Math.Abs(p.X-start.X)<4&&Math.Abs(p.Y-start.Y)>=4)dx=0;
    if(Math.Abs(p.Y-start.Y)<4&&Math.Abs(p.X-start.X)>=4)dy=0;
    double ax=Clamp(start.X/width,.25,.75),ay=Clamp(start.Y/height,.25,.75);
    double sx=ox+(ax-.5)*bw/oz,sy=oy+(ay-.5)*bh/oz;
    z=Clamp(Math.Max(Required(sx,ax+dx,bw),Required(sy,ay+dy,bh)),oz,4);
    x=sx+(.5-ax-dx)*bw/z;y=sy+(.5-ay-dy)*bh/z;Draw();
  }
  public void End(){active=false;surface.ClearValue(FrameworkElement.CursorProperty);Save();}
  public void Zoom(Point p,int delta){
    double old=z;
    z=Clamp(z*Math.Pow(1.12,delta/120.0),1,4);
    x+=(p.X/width-.5)*bw*(1/old-1/z);y+=(p.Y/height-.5)*bh*(1/old-1/z);
    Draw();Save();
  }
  void Save(){
    if(file==null)return;
    string tmp=file+"."+Guid.NewGuid().ToString("N");
    try{
       Directory.CreateDirectory(Path.GetDirectoryName(file));
       try{
         File.WriteAllText(tmp,string.Format(CultureInfo.InvariantCulture,"{0:R} {1:R} {2:R}",z,x,y));
         if(File.Exists(file))File.Replace(tmp,file,null);else File.Move(tmp,file);
       }finally{if(File.Exists(tmp))File.Delete(tmp);}
    }catch(IOException e){surface.ToolTip=e.Message;}catch(UnauthorizedAccessException e){surface.ToolTip=e.Message;}
  }
 }
}

'@
            }
            [void][SveaLocal.Hero]::Attach($shot,$panFile)
        }
"""

def ps(s):
 s=change(s,'$original=$shot.Source','$original=$null')
 s=change(s,'$artButton.ContextMenu=$artMenu',r'''$artButton.ContextMenu=$artMenu
    $addEmptySlot={
        param($img,$small)
        $panel=[Windows.Controls.StackPanel]::new()
        $panel.VerticalAlignment='Center'
        $panel.HorizontalAlignment='Center'
        if(!$small){$panel.Margin='340,0,0,0'}
        $title=[Windows.Controls.TextBlock]::new()
        $title.Text='TITLE'
        $title.Foreground='#F0F6FF'
        $title.FontWeight='Bold'
        $title.FontSize=if($small){14}else{32}
        $title.TextAlignment='Center'
        $title.TextWrapping='Wrap'
        $title.MaxWidth=if($small){255}else{575}
        if(!$small){[void]$panel.Children.Add($title)}
        $link=[Windows.Controls.TextBlock]::new()
        $link.Text='Click to add your own image'
        $link.Foreground='#69E4BD'
        $link.FontSize=if($small){14}else{20}
        $link.HorizontalAlignment='Center'
        $link.Margin='0,9,0,0'
        $link.TextDecorations=[Windows.TextDecorations]::Underline
        [void]$panel.Children.Add($link)
        $panel.Cursor='Hand'
        $panel.Background='Transparent'
        $index=if($small){2}else{0}
        $panel.Tag=$artMenu.Items[$index]
        $panel.Add_MouseLeftButtonUp({param($sender,$eventArgs)
            $eventArgs.Handled=$true
            $sender.Tag.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.MenuItem]::ClickEvent))
        }.GetNewClosure())
        $bind=[Windows.Data.Binding]::new('Source')
        $bind.Source=$img
        $style=[Windows.Style]::new([Windows.Controls.StackPanel])
        [void]$style.Setters.Add([Windows.Setter]::new([Windows.UIElement]::VisibilityProperty,[Windows.Visibility]::Collapsed))
        $empty=[Windows.DataTrigger]::new()
        $empty.Binding=$bind
        $empty.Value=$null
        [void]$empty.Setters.Add([Windows.Setter]::new([Windows.UIElement]::VisibilityProperty,[Windows.Visibility]::Visible))
        [void]$style.Triggers.Add($empty)
        $panel.Style=$style
        [void]$img.Parent.Children.Add($panel)
    }.GetNewClosure()
    & $addEmptySlot $shot $false'''.replace('TITLE',TITLE))
 a="[void]$pictures.Add($skin.FindName('Picture'))"
 s=change(s,a,a+"\n        & $addEmptySlot $skin.FindName('Picture') $true")
 s=s.replace('\r\n','\n')
 slot='        foreach($picture in $pictures){$picture.Source=if($override){$override}else{$shot.Source}}\n'
 s=change(s,slot,slot+PAN)
 button="    $artButton.Content='Artwork'\n"
 s=change(s,button,button+"    $artButton.ToolTip='Drag the artwork to move it. Scroll to zoom.'\n")
 return s


def one(z, suffix):
 (n,)=[n for n in z.namelist() if n.lower().endswith(suffix)]
 return n

def variant(z):
 if z.testzip() or len(set(z.namelist()))!=len(z.namelist()): raise ValueError('Invalid input archive')
 code=one(z,('startmenu.ps1','scarlet-menu.ps1','tc5-menu.ps1'))
 raw=z.read(code)
 s=ps(raw.decode('utf-8-sig'))
 patch={code:(b'\xef\xbb\xbf' if raw.startswith(b'\xef\xbb\xbf') else b'')+s.encode()}
 if code.endswith('scarlet-menu.ps1'):
  m=one(z,'scarlet-menu.xaml')
  x,count=re.subn(b'iVBORw0KGgo[A-Za-z0-9+/=]{100000,}',base64.b64encode(blank),z.read(m))
  if count!=1: raise ValueError('Unexpected background layout')
  patch[m]=x
 else: patch[one(z,('arcade-home.png','skyline.png'))]=blank
 n=one(z,'-update.ps1')
 b=z.read(n)
 if code.endswith('tc5-menu.ps1'):
  b=change(b,b"'Time-Crisis-5-Launcher-Setup.exe'",b"'No-Artwork-Time-Crisis-5-Launcher-Setup.exe'")
 else:
  b=change(b,b'"$($Game.Bundle)-$($Release.tag_name).zip"',b'"No-Artwork-$($Game.Bundle)-$($Release.tag_name).zip"')
  b=change(b,b'/$($game.Bundle)-$tag.zip',b'/No-Artwork-$($game.Bundle)-$tag.zip')
 patch[n]=b
 if not code.endswith('tc5-menu.ps1'):
  m=one(z,'/package-manifest.json')
  b=z.read(m)
  for n,new in patch.items(): b=change(b,sha(z.read(n)).encode(),sha(new).encode())
  patch[m]=b
 return patch

def build(path):
 path=Path(path)
 out=path.with_name('No-Artwork-'+path.name)
 with ZipFile(path) as z:
  patch=variant(z)
  with ZipFile(out,'w',zipfile.ZIP_DEFLATED,compresslevel=6) as w:
   for item in z.infolist():
    n=item.filename
    info=zipfile.ZipInfo(n,item.date_time)
    info.external_attr=item.external_attr
    w.writestr(info,patch[n] if n in patch else z.read(n),compress_type=zipfile.ZIP_DEFLATED,compresslevel=6)
  with ZipFile(out) as w:
   if w.testzip() or w.namelist()!=z.namelist(): raise ValueError('Archive mismatch')
   for n in z.namelist():
    if w.read(n)!=(patch[n] if n in patch else z.read(n)): raise ValueError(n)
   if path.suffix=='.zip':
    m=one(w,'/package-manifest.json')
    for f in json.loads(w.read(m).decode('utf-8-sig'))['files']:
     if sha(w.read(m.rsplit('/',1)[0]+'/'+f['path']))!=f['sha256']: raise ValueError(f['path'])
 return out

if __name__=='__main__': print(build(sys.argv[1]))
