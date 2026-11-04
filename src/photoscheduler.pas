unit PhotoScheduler;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, PhotoCore;

function ScheduleTaskPrefix: string;
procedure ApplySchedule(Settings: TAppSettings; const State: TAppState);
procedure RearmTimer(const State: TAppState);
procedure RemoveSchedule;

implementation

uses Process, DateUtils, Windows, PhotoStorage, PhotoPlatform, PhotoScheduleXML;

function ScheduleTaskPrefix: string;
begin
  Result := 'PhotoWallpaper-' + InstallationID;
end;

procedure WriteXML(const FileName, XML: string);
var Stream: TFileStream; Text: UnicodeString; BOM: Word;
begin
  Text := UTF8Decode(XML);
  BOM := $FEFF;
  Stream := TFileStream.Create(FileName, fmCreate);
  try
    Stream.WriteBuffer(BOM, SizeOf(BOM));
    if Text <> '' then Stream.WriteBuffer(Text[1], Length(Text) * SizeOf(WideChar));
  finally Stream.Free; end;
end;

function RunSchTasks(const Args: array of string; out Output: string): Integer;
var P: TProcess; I, N: Integer; Buffer: array[0..4095] of Byte;
  Part: RawByteString; WideOutput: UnicodeString; Started: QWord;
  procedure Drain;
  begin
    while P.Output.NumBytesAvailable > 0 do
    begin
      N := P.Output.Read(Buffer, SizeOf(Buffer));
      if N <= 0 then Break;
      SetString(Part, PAnsiChar(@Buffer[0]), N);
      Output := Output + Part;
    end;
  end;
begin
  P := TProcess.Create(nil);
  try
    P.Executable := SystemExe('schtasks.exe');
    for I := Low(Args) to High(Args) do P.Parameters.Add(Args[I]);
    P.Options := [poUsePipes, poStderrToOutPut, poNoConsole];
    Output := '';
    P.Execute;
    Started := GetTickCount64;
    while P.Running do
    begin
      Drain;
      if GetTickCount64 - Started > 30000 then
      begin
        P.Terminate(1);
        raise Exception.Create(UTF8String('Планировщик не ответил за 30 секунд'));
      end;
      Sleep(20);
    end;
    Drain;
    Result := P.ExitStatus;
    { schtasks writes text in the console OEM code page. }
    if Output <> '' then
    begin
      N := MultiByteToWideChar(CP_OEMCP, 0, PChar(Output), Length(Output), nil, 0);
      if N > 0 then
      begin
        SetLength(WideOutput, N);
        MultiByteToWideChar(CP_OEMCP, 0, PChar(Output), Length(Output), PWideChar(WideOutput), N);
        Output := UTF8Encode(WideOutput);
      end;
    end;
  finally P.Free; end;
end;

procedure InstallTask(const Suffix, XML: string);
var FileName, Output: string; Code: Integer;
begin
  FileName := AppFile('task-' + Suffix + '.xml');
  WriteXML(FileName, XML);
  Code := RunSchTasks(['/Create', '/TN', ScheduleTaskPrefix + '-' + Suffix, '/XML', FileName, '/F'], Output);
  if Code <> 0 then
    raise Exception.CreateFmt(UTF8String('Не удалось зарегистрировать задание %s (код %d): %s'),
      [Suffix, Code, Trim(Output)]);
end;

procedure DeleteTask(const Suffix: string);
var Output: string; Code: Integer;
begin
  { Only query/delete task names belonging to this EXE path and Windows user. }
  Code := RunSchTasks(['/Query', '/TN', ScheduleTaskPrefix + '-' + Suffix], Output);
  if Code <> 0 then Exit; // An absent task is already in the requested state.
  Code := RunSchTasks(['/Delete', '/TN', ScheduleTaskPrefix + '-' + Suffix, '/F'], Output);
  if Code <> 0 then raise Exception.Create(UTF8String('Не удалось удалить задание: ') + Trim(Output));
end;

procedure RemoveSchedule;
begin
  DeleteTask('Session');
  DeleteTask('Check');
end;

function NextRun(const State: TAppState): TDateTime;
var UTC: TDateTime;
begin
  UTC := LocalTimeToUniversal(Now);
  if State.LastSuccessUTC > 0 then Result := State.LastSuccessUTC + ThreeHours + 1 / SecsPerDay
  else Result := UTC + ThreeHours;
  if Result <= UTC then Result := UTC + 30 / SecsPerDay;
  Result := UniversalTimeToLocal(Result);
end;

procedure RearmTimer(const State: TAppState);
begin
  InstallTask('Check', CheckTaskXML(ExpandFileName(ParamStr(0)), AppDirectory,
    UserSID, cmThreeHours, NextRun(State)));
end;

procedure ApplySchedule(Settings: TAppSettings; const State: TAppState);
begin
  if not Settings.AutoEnabled then
  begin
    RemoveSchedule;
    Exit;
  end;
  InstallTask('Session', SessionTaskXML(ExpandFileName(ParamStr(0)), AppDirectory, UserSID));
  InstallTask('Check', CheckTaskXML(ExpandFileName(ParamStr(0)), AppDirectory,
    UserSID, Settings.Mode, NextRun(State)));
end;

end.
