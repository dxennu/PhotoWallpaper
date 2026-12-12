unit PhotoScheduler;

{$I photocompiler.inc}

interface

uses PhotoCompat, Classes, SysUtils, PhotoCore;

function ScheduleTaskPrefix: string;
procedure ApplySchedule(Settings: TAppSettings; const State: TAppState);
procedure RearmTimer(const State: TAppState);
procedure RemoveSchedule;

implementation

uses PhotoProcess, DateUtils, Windows, ActiveX, ComObj, Variants,
  PhotoStorage, PhotoPlatform, PhotoScheduleXML;

type
  { Prefix of the Windows SDK ITaskFolder vtable, through GetTask.
    Keep the method order and stdcall/HRESULT signatures: safecall or an
    OleVariant call raises an exception before we can inspect "not found".
    The unused preceding methods are required to reach the correct COM slot.
    Collection/task outputs use their common IDispatch base interface. }
  IPhotoTaskFolder = interface(IDispatch)
    ['{8CFAC062-A080-4C15-9A88-AA7C2AF80DFC}']
    function Get_Name(out Value: WideString): HRESULT; stdcall;
    function Get_Path(out Value: WideString): HRESULT; stdcall;
    function GetFolder(const Path: WideString;
      out Folder: IPhotoTaskFolder): HRESULT; stdcall;
    function GetFolders(Flags: Longint; out Folders: IDispatch): HRESULT; stdcall;
    function CreateFolder(const SubFolderName: WideString; Sddl: OleVariant;
      out Folder: IPhotoTaskFolder): HRESULT; stdcall;
    function DeleteFolder(const SubFolderName: WideString;
      Flags: Longint): HRESULT; stdcall;
    function GetTask(const Path: WideString; out Task: IDispatch): HRESULT; stdcall;
  end;

function ScheduleTaskPrefix: string;
begin
  Result := PhotoAppPrefix + InstallationID;
end;

procedure WriteXML(const FileName, XML: string);
var Stream: TFileStream; Text: WideString; BOM: Word;
begin
  Text := PhotoWide(XML);
  BOM := $FEFF;
  Stream := TFileStream.Create(FileName, fmCreate);
  try
    Stream.WriteBuffer(BOM, SizeOf(BOM));
    if Text <> '' then Stream.WriteBuffer(Text[1], Length(Text) * SizeOf(WideChar));
  finally Stream.Free; end;
end;

function RunSchTasks(const Args: array of string; out Output: string): Integer;
begin
  Result := RunConsoleProcess(SystemExe('schtasks.exe'), Args, Output);
end;

procedure InstallTask(const Suffix, XML: string);
var FileName, Output: string; Code: Integer;
begin
  FileName := AppFile('task-' + Suffix + '.xml');
  WriteXML(FileName, XML);
  Code := RunSchTasks(['/Create', '/TN', ScheduleTaskPrefix + '-' + Suffix, '/XML', FileName, '/F'], Output);
  if Code <> 0 then
    raise Exception.CreateFmt(PhotoText('Не удалось зарегистрировать задание %s (код %d): %s'),
      [Suffix, Code, Trim(Output)]);
end;

function TaskExists(const Name: string): Boolean;
var
  Service, Folder: OleVariant;
  RawFolder: IPhotoTaskFolder;
  Task: IDispatch;
  InitResult, QueryResult: HRESULT;
begin
  { schtasks reports the same nonzero exit code for "absent" and access/service
    errors. Use the built-in COM API only to disambiguate a failed query. }
  InitResult := CoInitialize(nil);
  if (InitResult < 0) and (Cardinal(InitResult) <> $80010106 {RPC_E_CHANGED_MODE}) then
    OleCheck(InitResult);
  try
    Service := CreateOleObject('Schedule.Service');
    try
      Service.Connect;
      Folder := Service.GetFolder(WideString('\'));
      RawFolder := IDispatch(Folder) as IPhotoTaskFolder;
      QueryResult := RawFolder.GetTask(PhotoWide(Name), Task);
      if Cardinal(QueryResult) = $80070002 {HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND)} then
        Result := False
      else
      begin
        { Access denied, unavailable service, etc. must still abort the save. }
        OleCheck(QueryResult);
        Result := True;
      end;
    finally
      Task := nil;
      RawFolder := nil;
      Folder := Unassigned;
      Service := Unassigned;
    end;
  finally
    if InitResult >= 0 then CoUninitialize;
  end;
end;

procedure DeleteTask(const Suffix: string);
var Output: string; Code: Integer;
begin
  { Only query/delete task names belonging to this EXE path and Windows user. }
  Code := RunSchTasks(['/Query', '/TN', ScheduleTaskPrefix + '-' + Suffix], Output);
  if (Code <> 0) and not TaskExists(ScheduleTaskPrefix + '-' + Suffix) then Exit;
  Code := RunSchTasks(['/Delete', '/TN', ScheduleTaskPrefix + '-' + Suffix, '/F'], Output);
  if Code <> 0 then raise Exception.Create(PhotoText('Не удалось удалить задание: ') + Trim(Output));
end;

procedure RemoveSchedule;
begin
  DeleteTask('Session');
  DeleteTask('Check');
  DeleteTask('Tray');
end;

function NextRun(const State: TAppState): TDateTime;
var UTC: TDateTime;
begin
  UTC := PhotoLocalToUTC(Now);
  if State.LastSuccessUTC > 0 then Result := State.LastSuccessUTC + ThreeHours + 1 / SecsPerDay
  else Result := UTC + ThreeHours;
  if Result <= UTC then Result := UTC + 30 / SecsPerDay;
  Result := PhotoUTCToLocal(Result);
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
  InstallTask('Tray', TrayTaskXML(ExpandFileName(ParamStr(0)), AppDirectory, UserSID));
end;

end.
