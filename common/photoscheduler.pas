unit PhotoScheduler;

{$I photocompiler.inc}

interface

uses PhotoCompat, Classes, SysUtils, PhotoCore;

function ScheduleTaskPrefix: string;
procedure SaveScheduledSettings(Settings: TAppSettings; const State: TAppState);
procedure RearmTimer(const State: TAppState);

implementation

uses PhotoProcess, DateUtils, Windows, ActiveX, ComObj, Variants,
  Contnrs, PhotoStorage, PhotoPlatform, PhotoScheduleXML, PhotoScheduleTasks;

type
  { Prefix of the Windows SDK ITaskFolder vtable, through DeleteTask.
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
    function GetTasks(Flags: Longint; out Tasks: IDispatch): HRESULT; stdcall;
    function DeleteTask(const Name: WideString; Flags: Longint): HRESULT; stdcall;
  end;

  TWindowsPhotoTaskStore = class(TPhotoTaskStore)
  private
    FService, FFolder: OleVariant;
    FRawFolder: IPhotoTaskFolder;
    FSettings: TAppSettings;
    FUserSID: string;
    FComInitialized: Boolean;
  public
    constructor Create(Settings: TAppSettings);
    destructor Destroy; override;
    procedure ReadTasks(Tasks: TObjectList); override;
    procedure DeleteTask(const Name: string); override;
    procedure WriteTask(Task: TPhotoScheduledTask); override;
    procedure SaveConfiguration; override;
    function TaskExists(const Name: string): Boolean;
  end;

function ScheduleTaskPrefix: string;
begin
  Result := PhotoAppPrefix + InstallationID;
end;

procedure WriteXML(const FileName: string; const Text: WideString);
var Stream: TFileStream; BOM: Word;
begin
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

function PhotoLookupAccountName(SystemName, AccountName: PWideChar; SID: Pointer;
  var SIDSize: DWORD; Domain: PWideChar; var DomainSize, SIDUse: DWORD): BOOL; stdcall;
  external 'advapi32.dll' name 'LookupAccountNameW';
function PhotoConvertSidToString(SID: Pointer; out Text: PWideChar): BOOL; stdcall;
  external 'advapi32.dll' name 'ConvertSidToStringSidW';

function AccountSID(const Account: WideString): string;
var SIDSize, DomainSize, SIDUse, Code: DWORD;
  SID: Pointer; Domain: array of WideChar; Text: PWideChar;
begin
  Result := PhotoText(Account);
  if SameText(Copy(Result, 1, 4), 'S-1-') then Exit;
  SIDSize := 0;
  DomainSize := 0;
  PhotoLookupAccountName(nil, PWideChar(Account), nil, SIDSize, nil, DomainSize, SIDUse);
  Code := GetLastError;
  if Code = ERROR_NONE_MAPPED then begin Result := ''; Exit; end;
  if Code <> ERROR_INSUFFICIENT_BUFFER then
    raise Exception.Create(SysErrorMessage(Code));
  GetMem(SID, SIDSize);
  try
    SetLength(Domain, DomainSize + 1);
    if not PhotoLookupAccountName(nil, PWideChar(Account), SID, SIDSize,
      @Domain[0], DomainSize, SIDUse) then RaiseLastOSError;
    if not PhotoConvertSidToString(SID, Text) then RaiseLastOSError;
    try Result := PhotoText(WideString(Text)); finally LocalFree(HLOCAL(Text)); end;
  finally FreeMem(SID); end;
end;

constructor TWindowsPhotoTaskStore.Create(Settings: TAppSettings);
var InitResult: HRESULT;
begin
  inherited Create;
  FSettings := Settings;
  FUserSID := UserSID;
  InitResult := CoInitialize(nil);
  if (InitResult < 0) and (Cardinal(InitResult) <> $80010106 {RPC_E_CHANGED_MODE}) then
    OleCheck(InitResult);
  FComInitialized := InitResult >= 0;
  FService := CreateOleObject('Schedule.Service');
  FService.Connect;
  FFolder := FService.GetFolder(WideString('\'));
  FRawFolder := IDispatch(FFolder) as IPhotoTaskFolder;
end;

destructor TWindowsPhotoTaskStore.Destroy;
begin
  FRawFolder := nil;
  FFolder := Unassigned;
  FService := Unassigned;
  if FComInitialized then CoUninitialize;
  inherited Destroy;
end;

procedure TWindowsPhotoTaskStore.ReadTasks(Tasks: TObjectList);
var Collection, Task, Definition: OleVariant;
  I, Count: Integer; Name, Description, SID: string; Snapshot: TPhotoScheduledTask;
begin
  { Every released version registers tasks in the root folder. Include hidden
    tasks, and match both builds and every installation path for this user. }
  Collection := FFolder.GetTasks(1 {TASK_ENUM_HIDDEN});
  Count := Collection.Count;
  for I := 1 to Count do
  begin
    { Item is an indexed COM property, not a method. Brackets request
      DISPATCH_PROPERTYGET; parentheses fail in Delphi 7 with Member not found. }
    Task := Collection.Item[I];
    Name := PhotoText(WideString(Task.Name));
    if PhotoTaskSuffix(Name) = '' then Continue;
    Definition := Task.Definition;
    Description := PhotoText(WideString(Definition.RegistrationInfo.Description));
    SID := '';
    if Description = PhotoTaskDescription then
      SID := AccountSID(WideString(Definition.Principal.UserId));
    if not IsPhotoTaskForUser(Name, Description, SID, FUserSID) then
    begin
      if SameText(Name, ScheduleTaskPrefix + '-' + PhotoTaskSuffix(Name)) then
        raise Exception.Create(PhotoText('Имя задания занято другим заданием: ') + Name);
      Continue;
    end;
    if Integer(Definition.Principal.LogonType) <> 3 {TASK_LOGON_INTERACTIVE_TOKEN} then
      raise Exception.Create(PhotoText('Неподдерживаемый тип входа у задания: ') + Name);
    Snapshot := TPhotoScheduledTask.Create(Name, WideString(Task.Xml));
    try
      Snapshot.Security := WideString(Task.GetSecurityDescriptor(4 {DACL_SECURITY_INFORMATION}));
      Tasks.Add(Snapshot);
    except Snapshot.Free; raise; end;
  end;
end;

function TWindowsPhotoTaskStore.TaskExists(const Name: string): Boolean;
var Task: IDispatch; QueryResult: HRESULT;
begin
  QueryResult := FRawFolder.GetTask(PhotoWide(Name), Task);
  if Cardinal(QueryResult) = $80070002 {ERROR_FILE_NOT_FOUND} then Result := False
  else begin OleCheck(QueryResult); Result := True; end;
end;

procedure TWindowsPhotoTaskStore.DeleteTask(const Name: string);
var Code: HRESULT;
begin
  { Raw HRESULT also handles a task removed since the snapshot without stopping
    Delphi's debugger on an expected OLE exception. Real errors still propagate. }
  Code := FRawFolder.DeleteTask(PhotoWide(Name), 0);
  if Cardinal(Code) <> $80070002 {ERROR_FILE_NOT_FOUND} then OleCheck(Code);
end;

procedure TWindowsPhotoTaskStore.WriteTask(Task: TPhotoScheduledTask);
var FileName, Output: string; Code: Integer; Registered: OleVariant;
  RawTask: IDispatch;
begin
  FileName := AppFile('task-' + PhotoTaskSuffix(Task.Name) + '.xml');
  WriteXML(FileName, Task.XML);
  Code := RunSchTasks(['/Create', '/TN', Task.Name, '/XML', FileName, '/F'], Output);
  if Code <> 0 then
    raise Exception.CreateFmt(PhotoText('Не удалось зарегистрировать задание %s (код %d): %s'),
      [Task.Name, Code, Trim(Output)]);
  if Task.Security <> '' then
  begin
    OleCheck(FRawFolder.GetTask(PhotoWide(Task.Name), RawTask));
    Registered := RawTask;
    Registered.SetSecurityDescriptor(Task.Security, $10 {TASK_DONT_ADD_PRINCIPAL_ACE});
  end;
end;

procedure TWindowsPhotoTaskStore.SaveConfiguration;
begin
  SaveSettings(FSettings);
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
var Lock: TAppMutex; Store: TWindowsPhotoTaskStore; Task: TPhotoScheduledTask;
begin
  Lock := TAppMutex.Create('schedule', 10000, True);
  try
    if not Lock.Acquired then
      raise Exception.Create(PhotoText('Другая копия приложения обновляет Планировщик.'));
    Store := TWindowsPhotoTaskStore.Create(nil);
    try
      { A copy superseded by another installation must not recreate its timer. }
      if not Store.TaskExists(ScheduleTaskPrefix + '-Check') then Exit;
      Task := TPhotoScheduledTask.Create(ScheduleTaskPrefix + '-Check',
        PhotoWide(CheckTaskXML(ExpandFileName(ParamStr(0)), AppDirectory,
          UserSID, cmThreeHours, NextRun(State))));
      try Store.WriteTask(Task); finally Task.Free; end;
    finally Store.Free; end;
  finally Lock.Free; end;
end;

procedure SaveScheduledSettings(Settings: TAppSettings; const State: TAppState);
var Lock: TAppMutex; Store: TWindowsPhotoTaskStore; Tasks: TObjectList;
  Exe, SID, Prefix: string;
begin
  Lock := TAppMutex.Create('schedule', 10000, True);
  try
    if not Lock.Acquired then
      raise Exception.Create(PhotoText('Другая копия приложения обновляет Планировщик.'));
    Store := TWindowsPhotoTaskStore.Create(Settings);
    try
      Tasks := TObjectList.Create(True);
      try
        if Settings.AutoEnabled then
        begin
          Exe := ExpandFileName(ParamStr(0));
          SID := UserSID;
          Prefix := ScheduleTaskPrefix;
          Tasks.Add(TPhotoScheduledTask.Create(Prefix + '-Session',
            PhotoWide(SessionTaskXML(Exe, AppDirectory, SID))));
          Tasks.Add(TPhotoScheduledTask.Create(Prefix + '-Check',
            PhotoWide(CheckTaskXML(Exe, AppDirectory, SID, Settings.Mode, NextRun(State)))));
          Tasks.Add(TPhotoScheduledTask.Create(Prefix + '-Tray',
            PhotoWide(TrayTaskXML(Exe, AppDirectory, SID))));
        end;
        ReplacePhotoTasks(Store, Tasks);
      finally Tasks.Free; end;
    finally Store.Free; end;
  finally Lock.Free; end;
end;

end.
