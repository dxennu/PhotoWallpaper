program ScheduleTasksTests;

{$APPTYPE CONSOLE}
{$I ..\common\photocompiler.inc}

uses SysUtils, Classes, Contnrs, PhotoCompat, PhotoScheduleTasks;

type
  TFault = (fNone, fRead, fDelete, fWrite, fSave, fRollback);
  TMemoryStore = class(TPhotoTaskStore)
  public
    Tasks: TObjectList;
    Fault: TFault;
    FailAt, Deletes, Writes, Saves: Integer;
    FailAfterMutation: Boolean;
    constructor Create;
    destructor Destroy; override;
    function Find(const Name: string): Integer;
    procedure ReadTasks(List: TObjectList); override;
    procedure DeleteTask(const Name: string); override;
    procedure WriteTask(Task: TPhotoScheduledTask); override;
    procedure SaveConfiguration; override;
  end;

var Passed: Integer;

procedure Check(Value: Boolean; const Name: string);
begin
  if not Value then raise Exception.Create('FAIL: ' + Name);
  Inc(Passed);
  WriteLn('PASS: ', Name);
end;

function CopyTask(Task: TPhotoScheduledTask): TPhotoScheduledTask;
begin
  Result := TPhotoScheduledTask.Create(Task.Name, Task.XML);
  Result.Security := Task.Security;
end;

constructor TMemoryStore.Create;
begin
  inherited Create;
  Tasks := TObjectList.Create(True);
end;

destructor TMemoryStore.Destroy;
begin
  Tasks.Free;
  inherited Destroy;
end;

function TMemoryStore.Find(const Name: string): Integer;
var I: Integer;
begin
  Result := -1;
  for I := 0 to Tasks.Count - 1 do
    if SameText(TPhotoScheduledTask(Tasks[I]).Name, Name) then
    begin Result := I; Exit; end;
end;

procedure TMemoryStore.ReadTasks(List: TObjectList);
var I: Integer;
begin
  for I := 0 to Tasks.Count - 1 do
    if PhotoTaskSuffix(TPhotoScheduledTask(Tasks[I]).Name) <> '' then
      List.Add(CopyTask(TPhotoScheduledTask(Tasks[I])));
  if Fault = fRead then raise Exception.Create('read failed');
end;

procedure TMemoryStore.DeleteTask(const Name: string);
var I: Integer; Fail: Boolean;
begin
  Inc(Deletes);
  Fail := (Fault = fDelete) and (Deletes = FailAt);
  if Fail and not FailAfterMutation then raise Exception.Create('delete failed');
  I := Find(Name);
  if I >= 0 then Tasks.Delete(I);
  if Fail then raise Exception.Create('delete failed after mutation');
end;

procedure TMemoryStore.WriteTask(Task: TPhotoScheduledTask);
var I: Integer; Fail: Boolean;
begin
  Inc(Writes);
  Fail := ((Fault = fWrite) and (Writes = FailAt)) or
    ((Fault = fRollback) and (Task.Security <> ''));
  if Fail and not FailAfterMutation then raise Exception.Create('write failed');
  I := Find(Task.Name);
  if I >= 0 then Tasks.Delete(I);
  Tasks.Add(CopyTask(Task));
  if Fail then raise Exception.Create('write failed after mutation');
end;

procedure TMemoryStore.SaveConfiguration;
begin
  Inc(Saves);
  if Fault in [fSave, fRollback] then raise Exception.Create('save failed');
end;

procedure FillOld(Store: TMemoryStore);
var Task: TPhotoScheduledTask;
begin
  Task := TPhotoScheduledTask.Create('PhotoWallpaper-D7-11223344-Session', 'old-d7');
  Task.Security := 'old-d7-dacl';
  Store.Tasks.Add(Task);
  Task := TPhotoScheduledTask.Create('PhotoWallpaper-55667788-Check', 'old-lazarus');
  Task.Security := 'old-lazarus-dacl';
  Store.Tasks.Add(Task);
  Task := TPhotoScheduledTask.Create('PhotoWallpaper-D7-11223344-Tray', 'old-tray');
  Task.Security := 'old-tray-dacl';
  Store.Tasks.Add(Task);
  Store.Tasks.Add(TPhotoScheduledTask.Create('Unrelated-task', 'unrelated'));
end;

procedure FillNew(Tasks: TObjectList);
begin
  { One reused name also verifies restoration after overwriting the same task. }
  Tasks.Add(TPhotoScheduledTask.Create('PhotoWallpaper-D7-11223344-Session', 'new-session'));
  Tasks.Add(TPhotoScheduledTask.Create('PhotoWallpaper-D7-11223344-Check', 'new-check'));
end;

procedure CheckOld(Store: TMemoryStore);
var I: Integer;
begin
  Check(Store.Tasks.Count = 4, 'original task count restored');
  I := Store.Find('PhotoWallpaper-D7-11223344-Session');
  Check(I >= 0, 'old D7 task restored');
  Check((TPhotoScheduledTask(Store.Tasks[I]).XML = 'old-d7') and
    (TPhotoScheduledTask(Store.Tasks[I]).Security = 'old-d7-dacl'), 'old D7 XML and DACL restored');
  I := Store.Find('PhotoWallpaper-55667788-Check');
  Check(I >= 0, 'old Lazarus task restored');
  Check((TPhotoScheduledTask(Store.Tasks[I]).XML = 'old-lazarus') and
    (TPhotoScheduledTask(Store.Tasks[I]).Security = 'old-lazarus-dacl'), 'old Lazarus XML and DACL restored');
  I := Store.Find('PhotoWallpaper-D7-11223344-Tray');
  Check(I >= 0, 'legacy tray restored on rollback');
  Check((TPhotoScheduledTask(Store.Tasks[I]).XML = 'old-tray') and
    (TPhotoScheduledTask(Store.Tasks[I]).Security = 'old-tray-dacl'), 'legacy tray XML and DACL restored');
  Check(Store.Find('Unrelated-task') >= 0, 'unrelated task retained');
end;

procedure TestNames;
begin
  Check(PhotoTaskSuffix('PhotoWallpaper-D7-0123abEF-Session') = 'Session', 'D7 legacy name');
  Check(PhotoTaskSuffix('photowallpaper-ABCDEF01-check') = 'check', 'Lazarus case-insensitive name');
  Check(PhotoTaskSuffix('PhotoWallpaper-01234567-Tray') = 'Tray', 'tray name');
  Check(PhotoTaskSuffix('PhotoWallpaper-01234567-Backup') = '', 'unknown suffix rejected');
  Check(PhotoTaskSuffix('PhotoWallpaper-D7-0123456-Check') = '', 'short ID rejected');
  Check(PhotoTaskSuffix('PhotoWallpaper-012345678-Check') = '', 'long ID rejected');
  Check(PhotoTaskSuffix('PhotoWallpaper-0123456Z-Check') = '', 'nonhex ID rejected');
  Check(PhotoTaskSuffix('Other-01234567-Check') = '', 'other prefix rejected');
  Check(PhotoTaskSuffix('PhotoWallpaper-01234567-Check-extra') = '', 'suffix extension rejected');
  Check(PhotoTaskSuffix('') = '', 'empty name rejected');
  Check(IsPhotoTaskForUser('PhotoWallpaper-01234567-Check', PhotoTaskDescription,
    'S-1-5-21-1', 'S-1-5-21-1'), 'own task recognized');
  Check(not IsPhotoTaskForUser('PhotoWallpaper-01234567-Check', PhotoTaskDescription,
    'S-1-5-21-2', 'S-1-5-21-1'), 'another Windows user excluded');
  Check(not IsPhotoTaskForUser('PhotoWallpaper-01234567-Check', 'some other application',
    'S-1-5-21-1', 'S-1-5-21-1'), 'similar name without application marker excluded');
  Check(not IsPhotoTaskForUser('PhotoWallpaper-01234567-Check', PhotoTaskDescription,
    '', ''), 'unknown user excluded');
end;

procedure TestSuccess;
var Store: TMemoryStore; Tasks: TObjectList;
begin
  Store := TMemoryStore.Create;
  Tasks := TObjectList.Create(True);
  try
    FillOld(Store);
    FillNew(Tasks);
    ReplacePhotoTasks(Store, Tasks);
    Check(Store.Tasks.Count = 3, 'two new tasks plus unrelated task');
    Check(Store.Find('PhotoWallpaper-55667788-Check') < 0, 'other build and path removed');
    Check(Store.Find('PhotoWallpaper-D7-11223344-Tray') < 0, 'legacy tray removed without replacement');
    Check(Store.Saves = 1, 'configuration saved after task replacement');
    ReplacePhotoTasks(Store, Tasks);
    Check(Store.Tasks.Count = 3, 'repeated save does not duplicate tasks');
    Tasks.Clear;
    ReplacePhotoTasks(Store, Tasks);
    Check((Store.Tasks.Count = 1) and (Store.Find('Unrelated-task') = 0), 'disabled mode removes all application tasks');
    ReplacePhotoTasks(Store, Tasks);
    Check(Store.Tasks.Count = 1, 'repeated disabling tolerates absent tasks');
  finally Tasks.Free; Store.Free; end;
end;

procedure TestFailure(Fault: TFault; FailAt: Integer; AfterMutation: Boolean; Enabled: Boolean);
var Store: TMemoryStore; Tasks: TObjectList; Failed: Boolean;
begin
  Store := TMemoryStore.Create;
  Tasks := TObjectList.Create(True);
  try
    FillOld(Store);
    if Enabled then FillNew(Tasks);
    Store.Fault := Fault;
    Store.FailAt := FailAt;
    Store.FailAfterMutation := AfterMutation;
    Failed := False;
    try ReplacePhotoTasks(Store, Tasks);
    except on E: Exception do Failed := True; end;
    Check(Failed, 'operation failure reported');
    CheckOld(Store);
    if Fault = fRead then Check((Store.Deletes = 0) and (Store.Writes = 0), 'snapshot failure makes no changes');
    if Fault in [fRead, fDelete, fWrite] then Check(Store.Saves = 0, 'failed task update does not save settings');
  finally Tasks.Free; Store.Free; end;
end;

procedure TestRollbackFailure;
var Store: TMemoryStore; Tasks: TObjectList; ErrorText: string;
begin
  Store := TMemoryStore.Create;
  Tasks := TObjectList.Create(True);
  try
    FillOld(Store);
    FillNew(Tasks);
    Store.Fault := fRollback;
    ErrorText := '';
    try ReplacePhotoTasks(Store, Tasks);
    except on E: Exception do ErrorText := E.Message; end;
    Check(Pos('save failed', ErrorText) > 0, 'rollback error retains original error');
    Check(Pos('PhotoWallpaper-D7-11223344-Session', ErrorText) > 0, 'first failed restore identified');
    Check(Pos('PhotoWallpaper-55667788-Check', ErrorText) > 0, 'rollback continues after first error');
  finally Tasks.Free; Store.Free; end;
end;

var I: Integer;
begin
  TestNames;
  TestSuccess;
  TestFailure(fRead, 0, False, True);
  for I := 1 to 3 do
  begin
    TestFailure(fDelete, I, False, True);
    TestFailure(fDelete, I, True, True);
  end;
  for I := 1 to 2 do
  begin
    TestFailure(fWrite, I, False, True);
    TestFailure(fWrite, I, True, True);
  end;
  TestFailure(fSave, 0, False, True);
  TestFailure(fSave, 0, False, False);
  TestRollbackFailure;
  WriteLn('All ', Passed, ' scheduler checks passed.');
end.
