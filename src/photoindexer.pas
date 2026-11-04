unit PhotoIndexer;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, SyncObjs, PhotoCore;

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
  protected
    procedure Execute; override;
  public
    constructor Create(Folders: TStrings; const OutputFile: string);
    destructor Destroy; override;
    procedure Cancel;
    function Progress: TIndexProgress;
    function TakeIndex: TPhotoIndex;
  end;

implementation

uses PhotoExif, PhotoStorage{$IFDEF WINDOWS}, Windows{$ENDIF};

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

destructor TIndexThread.Destroy;
begin
  Terminate;
  if Suspended then Start;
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
        raise EInOutError.Create(UTF8String('Папка недоступна: ') + Folder);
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
          raise EInOutError.CreateFmt(UTF8String('Не удалось прочитать папку %s (код %d)'), [Folder, Code]);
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
              ((SR.Attr and FILE_ATTRIBUTE_REPARSE_POINT) <> 0);
            {$ELSE}
            SkipLink := (SR.Attr and faSymLink) <> 0;
            {$ENDIF}
            if not SkipLink then
            begin
              if (SR.Attr and faDirectory) <> 0 then Stack.Add(Path)
              else
              begin
                Ext := LowerCase(ExtractFileExt(Path));
                if (Ext = '.jpg') or (Ext = '.jpeg') then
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
          raise EInOutError.CreateFmt(UTF8String('Чтение папки прервано: %s (код %d)'), [Folder, Code]);
        {$ENDIF}
      finally
        SysUtils.FindClose(SR);
      end;
    end;
  finally
    Stack.Free;
  end;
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
      try FProgress.CurrentFolder := UTF8String('Сохранение индекса…'); finally FLock.Release; end;
      { Build the JSON separately. Publish only if cancellation was not requested. }
      SaveIndex(FOutputFile + '.building', FIndex);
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
