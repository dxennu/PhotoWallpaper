program PhotoWallpaper;

{$APPTYPE GUI}
{$I ..\..\common\photocompiler.inc}

uses
  Forms,
  MainForm in '..\..\ui\mainform.pas' {MainWindow},
  PhotoStartup in '..\..\common\photostartup.pas';

{$R PhotoWallpaper.manifest.res}

begin
  RunPhotoApplication;
end.
