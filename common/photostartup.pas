unit PhotoStartup;

{$I photocompiler.inc}

interface

procedure RunPhotoApplication;

implementation

uses Forms, SysUtils, Windows, MainForm, PhotoCompat, PhotoCore,
  PhotoPlatform, PhotoEngine, PhotoTray, PhotoStorage;

procedure RunPhotoApplication;
var
  UI: TAppMutex;
  Reason: TRunReason;
  I: Integer;
  AutoMode, TrayMode: Boolean;
  MessageText: string;
  Settings: TAppSettings;
begin
  Randomize;
  EnableDPIAwareness;
  AutoMode := False;
  TrayMode := False;
  Reason := rrCheck;
  for I := 1 to ParamCount do
  begin
    if ParamStr(I) = '--auto' then AutoMode := True
    else if ParamStr(I) = '--tray' then TrayMode := True
    else if ParamStr(I) = '--reason=session' then Reason := rrSession
    else if ParamStr(I) <> '--reason=check' then
    begin
      LogMessage(PhotoText('Неизвестный аргумент: ') + ParamStr(I));
      Halt(2);
    end;
  end;
  if AutoMode and TrayMode then
  begin
    LogMessage(PhotoText('Аргументы --auto и --tray нельзя использовать вместе.'));
    Halt(2);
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
    try
      UI := TAppMutex.Create('ui');
      if not UI.Acquired then
      begin
        if not TrayMode and not ActivatePhotoWindow then
          MessageBoxW(0, PWideChar(PhotoWide(PhotoText('Окно PhotoWallpaper уже открыто или ещё запускается.'))),
            'PhotoWallpaper', MB_OK or MB_ICONINFORMATION);
      end
      else
      begin
        if TrayMode then
        begin
          Settings := LoadSettings;
          try
            if not Settings.AutoEnabled then Exit;
          finally Settings.Free; end;
        end;
        {$IFDEF FPC}Application.Scaled := True;{$ENDIF}
        Application.Initialize;
        Application.Title := 'PhotoWallpaper';
        Application.CreateForm(TMainWindow, MainWindow);
        Application.ShowMainForm := not TrayMode or not MainWindow.TrayAvailable;
        {$IFNDEF FPC}
        if not Application.ShowMainForm then ShowWindow(Application.Handle, SW_HIDE);
        {$ENDIF}
        Application.Run;
      end;
    except
      on E: Exception do
      begin
        LogMessage(E.ClassName + ': ' + E.Message);
        MessageBoxW(0, PWideChar(PhotoWide(E.Message)), 'PhotoWallpaper', MB_OK or MB_ICONERROR);
      end;
    end;
  finally UI.Free; end;
end;

end.
