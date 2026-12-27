from pathlib import Path
import base64, hashlib, json, re, sys, zipfile
from zipfile import ZipFile

TITLE = 'Time Crisis 5'
def change(s,a,b):
 if s.count(a)!=1: raise ValueError('Expected exactly one '+a[:70])
 return s.replace(a,b)
blank=bytes.fromhex('89504e470d0a1a0a0000000d4948445200000001000000010802000000907753de0000000c49444154789c63109250030000900051047c7e930000000049454e44ae426082')
def sha(x): return hashlib.sha256(x).hexdigest()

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
