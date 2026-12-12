unit PhotoIndexer;

{$I photocompiler.inc}

interface

uses PhotoCompat, Classes, SysUtils, SyncObjs, PhotoCore;

type
  TIndexProgress = record
    CurrentFolder: string;
    Processed, Indexed, WithoutDate, Errors: Integer;
    Done, Cancelled: Boolean;
    ErrorMessage: string;
  end;
  TIndexThread = class(TThread)
  private
    FLock: SyncObjs.TCriticalSection;
    FFolders, FVisited: TStringList;
    FIndex: TPhotoIndex;
    FProgress: TIndexProgress;
    FOutputFile: string;
    FCancelRequested: Boolean;
    function IsCancelled: Boolean;
    procedure Scan;
    procedure AddError(const Text: string);
    procedure SaveProgress(Saved, Total: Integer; var Cancel: Boolean);
  protected
    procedure Execute; override;
  public
    constructor Create(Folders: TStrings; const OutputFile: string);
    destructor Destroy; override;
    procedure StartScanning;
    procedure Cancel;
    function Progress: TIndexProgress;
    function TakeIndex: TPhotoIndex;
  end;

implementation

uses PhotoExif, PhotoStorage{$IFDEF WINDOWS}, Windows{$ENDIF};

const
  { FILE_ATTRIBUTE_REPARSE_POINT is absent from the Delphi 7 Windows unit. }
  PhotoFileAttributeReparsePoint = $00000400;

constructor TIndexThread.Create(Folders: TStrings; const OutputFile: string);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FLock := SyncObjs.TCriticalSection.Create;
  FFolders := TStringList.Create;
  FFolders.Assign(Folders);
  FVisited := TStringList.Create;
  FVisited.Sorted := True;
  FVisited.CaseSensitive := True;
  FIndex := TPhotoIndex.Create;
  FOutputFile := OutputFile;
end;

procedure TIndexThread.StartScanning;
begin
  {$IFDEF FPC}Start;{$ELSE}Resume;{$ENDIF}
end;

destructor TIndexThread.Destroy;
begin
  Terminate;
  if Suspended then StartScanning;
  WaitFor;
  FIndex.Free;
  FVisited.Free;
  FFolders.Free;
  FLock.Free;
  inherited Destroy;
end;

function TIndexThread.Progress: TIndexProgress;
begin
  FLock.Acquire;
  try Result := FProgress; finally FLock.Release; end;
end;

procedure TIndexThread.Cancel;
begin
  FLock.Acquire;
  try FCancelRequested := True; finally FLock.Release; end;
end;

function TIndexThread.IsCancelled: Boolean;
begin
  FLock.Acquire;
  try Result := FCancelRequested or Terminated; finally FLock.Release; end;
end;

function TIndexThread.TakeIndex: TPhotoIndex;
begin
  WaitFor;
  Result := FIndex;
  FIndex := nil;
end;

procedure TIndexThread.AddError(const Text: string);
begin
  FLock.Acquire;
  try
    Inc(FProgress.Errors);
    { Keep the latest diagnostic visible without holding millions of messages. }
    FProgress.ErrorMessage := Text;
  finally
    FLock.Release;
  end;
end;

procedure TIndexThread.Scan;
var Stack: TStringList; Folder, Path, Key, Ext: string;
  SR: TSearchRec; I, Code: Integer; P: TPhoto; HasDate, SkipLink: Boolean;
begin
  Stack := TStringList.Create;
  try
    { An unavailable selected root aborts the rebuild, preserving the old index. }
    for I := 0 to FFolders.Count - 1 do
    begin
      Folder := ExpandFileName(FFolders[I]);
      if not DirectoryExists(Folder) then
        raise EInOutError.Create(PhotoText('Папка недоступна: ') + Folder);
      Stack.Add(Folder);
    end;
    while (Stack.Count > 0) and not IsCancelled do
    begin
      Folder := Stack[Stack.Count - 1];
      Stack.Delete(Stack.Count - 1);
      Key := NormalizedPath(Folder);
      if FVisited.IndexOf(Key) >= 0 then Continue;
      FVisited.Add(Key);
      FLock.Acquire;
      try FProgress.CurrentFolder := Folder; finally FLock.Release; end;
      Code := FindFirst(IncludeTrailingPathDelimiter(Folder) + '*', faAnyFile, SR);
      if Code <> 0 then
      begin
        {$IFDEF WINDOWS}
        if (Code <> ERROR_FILE_NOT_FOUND) and (Code <> ERROR_NO_MORE_FILES) then
          raise EInOutError.CreateFmt(PhotoText('Не удалось прочитать папку %s (код %d)'), [Folder, Code]);
        {$ENDIF}
        Continue;
      end;
      try
        repeat
          if IsCancelled then Exit;
          if (SR.Name <> '.') and (SR.Name <> '..') then
          begin
            Path := IncludeTrailingPathDelimiter(Folder) + SR.Name;
            {$IFDEF WINDOWS}
            SkipLink := ((SR.Attr and faDirectory) <> 0) and
              ((SR.Attr and PhotoFileAttributeReparsePoint) <> 0);
            {$ELSE}
            SkipLink := (SR.Attr and faSymLink) <> 0;
            {$ENDIF}
            if not SkipLink then
            begin
              if (SR.Attr and faDirectory) <> 0 then Stack.Add(Path)
              else
              begin
                Ext := LowerCase(ExtractFileExt(Path));
                if (Ext = '.jpg') or (Ext = '.jpeg') or (Ext = '.png') then
                begin
                  FLock.Acquire;
                  try Inc(FProgress.Processed); finally FLock.Release; end;
                  try
                    HasDate := ReadPhotoExif(Path, P.TakenAt, P.Orientation);
                    if HasDate then
                    begin
                      P.FileName := ExpandFileName(Path);
                      FIndex.Add(P);
                    end;
                    FLock.Acquire;
                    try
                      if HasDate then Inc(FProgress.Indexed)
                      else Inc(FProgress.WithoutDate);
                    finally FLock.Release; end;
                  except
                    on E: Exception do AddError(Path + ': ' + E.Message);
                  end;
                end;
              end;
            end;
          end;
          Code := FindNext(SR);
        until Code <> 0;
        {$IFDEF WINDOWS}
        if Code <> ERROR_NO_MORE_FILES then
          raise EInOutError.CreateFmt(PhotoText('Чтение папки прервано: %s (код %d)'), [Folder, Code]);
        {$ENDIF}
      finally
        SysUtils.FindClose(SR);
      end;
    end;
  finally
    Stack.Free;
  end;
end;

procedure TIndexThread.SaveProgress(Saved, Total: Integer; var Cancel: Boolean);
begin
  FLock.Acquire;
  try
    FProgress.CurrentFolder := Format(PhotoText('Сохранение индекса: %d из %d'), [Saved, Total]);
    if Saved = Total then
      FProgress.CurrentFolder := FProgress.CurrentFolder + PhotoText('. Завершение записи на диск...');
    Cancel := FCancelRequested or Terminated;
  finally FLock.Release; end;
end;

procedure TIndexThread.Execute;
var Published: Boolean;
begin
  Published := False;
  try
    Scan;
    if not IsCancelled then
    begin
      FIndex.IndexedAt := CaptureDateText(Now);
      FIndex.FoundCount := FProgress.Processed;
      FIndex.NoDateCount := FProgress.WithoutDate;
      FIndex.ErrorCount := FProgress.Errors;
      FLock.Acquire;
      try FProgress.CurrentFolder := PhotoText('Сохранение индекса…'); finally FLock.Release; end;
      { Save incrementally and check cancellation before publishing the new index. }
      SaveIndex(FOutputFile + '.building', FIndex, SaveProgress);
      if not IsCancelled then
      begin
        ReplaceFileAtomically(FOutputFile + '.building', FOutputFile);
        Published := True;
      end;
    end;
  except
    on E: Exception do
    begin
      FLock.Acquire;
      try
        FProgress.ErrorMessage := E.Message;
        FProgress.Cancelled := True;
      finally FLock.Release; end;
    end;
  end;
  if FileExists(FOutputFile + '.building') then SysUtils.DeleteFile(FOutputFile + '.building');
  FLock.Acquire;
  try
    FProgress.Cancelled := FProgress.Cancelled or
      ((FCancelRequested or Terminated) and not Published);
    FProgress.Done := True;
  finally FLock.Release; end;
end;

end.
