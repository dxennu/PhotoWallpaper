program WindowsUnitsCheck;

{$APPTYPE CONSOLE}
{$I ..\common\photocompiler.inc}
{$IFDEF FPC}
{$R ..\projects\lazarus\PhotoWallpaper.res}
{$ELSE}
{$R ..\projects\delphi7\PhotoWallpaper.manifest.res}
{$ENDIF}

uses SysUtils, PhotoCompat, PhotoCore, PhotoExif, PhotoStorage, PhotoIndexer,
  PhotoJSON, PhotoPlatform, PhotoProcess, PhotoRender, PhotoScheduler,
  PhotoScheduleXML, PhotoEngine, PhotoTray;

begin
  { Compile/link check only: no tasks are registered and no wallpaper is changed. }
  { Refer to the engine's address so the linker retains its GDI+ / Windows
    imports even though this test never changes wallpaper or registers tasks. }
  WriteLn('Wallpaper engine linked at: ', IntToHex(TPhotoUInt(@RunWallpaper), 8));
  WriteLn('Tray activation linked at: ', IntToHex(TPhotoUInt(@ActivatePhotoWindow), 8));
  WriteLn('Windows units linked successfully.');
end.
