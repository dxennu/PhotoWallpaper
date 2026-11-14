unit PhotoStartup;

{$I photocompiler.inc}

interface

procedure RunPhotoApplication;

implementation

uses Forms, SysUtils, Windows, MainForm, PhotoCompat, PhotoCore,
  PhotoPlatform, PhotoEngine;

procedure RunPhotoApplication;
var
  UI: TAppMutex;
  Reason: TRunReason;
  I: Integer;
  AutoMode: Boolean;
  MessageText: string;
begin
  Randomize;
  EnableDPIAwareness;
  AutoMode := False;
  Reason := rrCheck;
  for I := 1 to ParamCount do
  begin
    if ParamStr(I) = '--auto' then AutoMode := True
    else if ParamStr(I) = '--reason=session' then Reason := rrSession
    else if ParamStr(I) <> '--reason=check' then
    begin
      LogMessage(PhotoText('Неизвестный аргумент: ') + ParamStr(I));
      Halt(2);
    end;
  end;
  if AutoMode then
  begin
    try
      RunWallpaper(Reason, MessageText);
    except
      on E: Exception do
      begin
        LogMessage(PhotoText('Автоматическая смена: ') + E.ClassName + ': ' + E.Message);
        Halt(1);
      end;
    end;
    Halt(0);
  end;
  UI := nil;
  try
    UI := TAppMutex.Create('ui');
    if not UI.Acquired then
    begin
      MessageBoxW(0, PWideChar(PhotoWide(PhotoText('Окно PhotoWallpaper уже открыто.'))),
        'PhotoWallpaper', MB_OK or MB_ICONINFORMATION);
    end
    else
    begin
      {$IFDEF FPC}Application.Scaled := True;{$ENDIF}
      Application.Initialize;
      Application.Title := 'PhotoWallpaper';
      Application.CreateForm(TMainWindow, MainWindow);
      Application.Run;
    end;
  except
    on E: Exception do
    begin
      LogMessage(E.ClassName + ': ' + E.Message);
      MessageBoxW(0, PWideChar(PhotoWide(E.Message)), 'PhotoWallpaper', MB_OK or MB_ICONERROR);
    end;
  end;
  UI.Free;
end;

end.
