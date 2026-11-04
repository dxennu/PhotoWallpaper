program PhotoWallpaper;

{$mode objfpc}{$H+}{$codepage utf8}
{$IFNDEF WINDOWS}{$FATAL PhotoWallpaper targets Windows 10. Use Windows Lazarus to build the GUI.}{$ENDIF}

uses
  Interfaces, Forms, SysUtils, Windows,
  MainForm, PhotoCore, PhotoPlatform, PhotoEngine;

{$R *.res}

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
      LogMessage(UTF8String('Неизвестный аргумент: ') + ParamStr(I));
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
        LogMessage(UTF8String('Автоматическая смена: ') + E.ClassName + ': ' + E.Message);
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
      MessageBoxW(0, PWideChar(UnicodeString(UTF8String('Окно PhotoWallpaper уже открыто.'))),
        'PhotoWallpaper', MB_OK or MB_ICONINFORMATION);
    end
    else
    begin
      Application.Scaled := True;
      Application.Initialize;
      Application.Title := 'PhotoWallpaper';
      Application.CreateForm(TMainWindow, MainWindow);
      Application.Run;
    end;
  except
    on E: Exception do
    begin
      LogMessage(E.ClassName + ': ' + E.Message);
      MessageBoxW(0, PWideChar(UTF8Decode(E.Message)), 'PhotoWallpaper', MB_OK or MB_ICONERROR);
    end;
  end;
  UI.Free;
end.
