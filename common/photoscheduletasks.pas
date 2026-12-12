unit PhotoScheduleTasks;

{$I photocompiler.inc}

interface

uses Classes, SysUtils, Contnrs, PhotoCompat;

const PhotoTaskDescription = 'PhotoWallpaper: personal photo wallpaper';

type
  TPhotoScheduledTask = class
  public
    Name: string;
    XML, Security: WideString;
    constructor Create(const AName: string; const AXML: WideString);
  end;

  TPhotoTaskStore = class
  public
    { ReadTasks adds owned snapshots of this application's tasks for this user. }
    procedure ReadTasks(Tasks: TObjectList); virtual; abstract;
    procedure DeleteTask(const Name: string); virtual; abstract;
    procedure WriteTask(Task: TPhotoScheduledTask); virtual; abstract;
    procedure SaveConfiguration; virtual; abstract;
  end;

function PhotoTaskSuffix(const Name: string): string;
function IsPhotoTaskForUser(const Name, Description, TaskSID, CurrentSID: string): Boolean;
procedure ReplacePhotoTasks(Store: TPhotoTaskStore; NewTasks: TObjectList);

implementation

constructor TPhotoScheduledTask.Create(const AName: string; const AXML: WideString);
begin
  inherited Create;
  Name := AName;
  XML := AXML;
end;

function PhotoTaskSuffix(const Name: string): string;
var Tail, Suffix: string; I: Integer;
begin
  Result := '';
  if SameText(Copy(Name, 1, 18), 'PhotoWallpaper-D7-') then
    Tail := Copy(Name, 19, MaxInt)
  else if SameText(Copy(Name, 1, 15), 'PhotoWallpaper-') then
    Tail := Copy(Name, 16, MaxInt)
  else Exit;
  { Keep the legacy Tray suffix so settings saves also remove old tray tasks. }
  if Length(Tail) < 10 then Exit;
  for I := 1 to 8 do
    if not (Tail[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then Exit;
  if Tail[9] <> '-' then Exit;
  Suffix := Copy(Tail, 10, MaxInt);
  if SameText(Suffix, 'Session') or SameText(Suffix, 'Check') or
    SameText(Suffix, 'Tray') then Result := Suffix;
end;

function IsPhotoTaskForUser(const Name, Description, TaskSID, CurrentSID: string): Boolean;
begin
  Result := (PhotoTaskSuffix(Name) <> '') and (Description = PhotoTaskDescription) and
    (CurrentSID <> '') and SameText(TaskSID, CurrentSID);
end;

procedure ReplacePhotoTasks(Store: TPhotoTaskStore; NewTasks: TObjectList);
var Before: TObjectList; I, RemovedCount, WrittenCount: Integer;
  RollbackErrors, OriginalError: string;

  procedure RememberError(const Name, ErrorText: string);
  begin
    if RollbackErrors <> '' then RollbackErrors := RollbackErrors + sLineBreak;
    RollbackErrors := RollbackErrors + Name + ': ' + ErrorText;
  end;

begin
  Before := TObjectList.Create(True);
  try
    { Finish reading every snapshot before deleting anything. }
    Store.ReadTasks(Before);
    RemovedCount := 0;
    WrittenCount := 0;
    try
      for I := 0 to Before.Count - 1 do
      begin
        RemovedCount := I + 1;
        Store.DeleteTask(TPhotoScheduledTask(Before[I]).Name);
      end;
      for I := 0 to NewTasks.Count - 1 do
      begin
        { A failed command may still have changed Windows: include it in rollback. }
        WrittenCount := I + 1;
        Store.WriteTask(TPhotoScheduledTask(NewTasks[I]));
      end;
      Store.SaveConfiguration;
    except
      on E: Exception do
      begin
        OriginalError := E.Message;
        RollbackErrors := '';
        for I := WrittenCount - 1 downto 0 do
          try Store.DeleteTask(TPhotoScheduledTask(NewTasks[I]).Name);
          except on R: Exception do
            RememberError(TPhotoScheduledTask(NewTasks[I]).Name, R.Message); end;
        for I := 0 to RemovedCount - 1 do
          try Store.WriteTask(TPhotoScheduledTask(Before[I]));
          except on R: Exception do
            RememberError(TPhotoScheduledTask(Before[I]).Name, R.Message); end;
        if RollbackErrors <> '' then
          raise Exception.Create(OriginalError + sLineBreak +
            PhotoText('Не удалось полностью восстановить прежние задания:') +
            sLineBreak + RollbackErrors);
        raise;
      end;
    end;
  finally Before.Free; end;
end;

end.
