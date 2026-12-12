unit PhotoStorage;

{$I photocompiler.inc}

interface

uses PhotoCompat, Classes, SysUtils, PhotoJSON, PhotoCore;

const
  SettingsName = 'settings.json';
  IndexName = 'photo-index.json';
  StateName = 'state.json';

type
  TIndexSaveProgress = procedure(Saved, Total: Integer; var Cancel: Boolean) of object;

function AppDirectory: string;
function AppFile(const Name: string): string;
procedure AtomicWriteText(const FileName, Text: string);
procedure ReplaceFileAtomically(const TemporaryFile, FileName: string);
function ReadTextFile(const FileName: string): string;
function LoadSettings: TAppSettings;
procedure SaveSettings(Settings: TAppSettings);
function LoadState: TAppState;
procedure SaveState(const State: TAppState);
function LoadIndex(const FileName: string): TPhotoIndex;
procedure SaveIndex(const FileName: string; Index: TPhotoIndex;
  OnProgress: TIndexSaveProgress = nil);

implementation

uses {$IFDEF WINDOWS}Windows{$ELSE}BaseUnix{$ENDIF};

function AppDirectory: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(ParamStr(0))));
end;

function AppFile(const Name: string): string;
begin
  Result := AppDirectory + Name;
end;

procedure ReplaceFileAtomically(const TemporaryFile, FileName: string);
begin
  {$IFDEF WINDOWS}
  if not MoveFileExW(PWideChar(PhotoWide(TemporaryFile)),
    PWideChar(PhotoWide(FileName)), MOVEFILE_REPLACE_EXISTING or $00000008 {WRITE_THROUGH}) then
    RaiseLastOSError;
  {$ELSE}
  if fpRename(PChar(TemporaryFile), PChar(FileName)) <> 0 then RaiseLastOSError;
  {$ENDIF}
end;

procedure AtomicWriteText(const FileName, Text: string);
var Stream: TFileStream; Temp: string;
begin
  Temp := FileName + '.tmp';
  try
    Stream := TFileStream.Create(Temp, fmCreate);
    try
      if Text <> '' then Stream.WriteBuffer(Text[1], Length(Text));
      {$IFDEF WINDOWS}
      if not FlushFileBuffers(Stream.Handle) then RaiseLastOSError;
      {$ENDIF}
    finally
      Stream.Free;
    end;
    ReplaceFileAtomically(Temp, FileName);
  finally
    if FileExists(Temp) then SysUtils.DeleteFile(Temp);
  end;
end;

function ReadTextFile(const FileName: string): string;
var Stream: TFileStream;
begin
  Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    if Stream.Size > High(Integer) then raise EReadError.Create(PhotoText('Файл слишком большой'));
    SetLength(Result, Stream.Size);
    if Length(Result) > 0 then Stream.ReadBuffer(Result[1], Length(Result));
  finally
    Stream.Free;
  end;
end;

function ReadObject(const FileName: string; MaxVersion: Integer = 1): TJSONObject;
var Data: TJSONData;
begin
  Data := GetJSON(ReadTextFile(FileName));
  if Data.JSONType <> jtObject then
  begin
    Data.Free;
    raise EReadError.Create(PhotoText('Ожидался объект JSON: ') + FileName);
  end;
  Result := TJSONObject(Data);
  try
    if (Result.Get('version', 0) < 1) or (Result.Get('version', 0) > MaxVersion) then
      raise EReadError.Create(PhotoText('Неизвестная версия файла: ') + FileName);
  except
    Result.Free;
    raise;
  end;
end;

function LoadSettings: TAppSettings;
var Obj: TJSONObject; Arr: TJSONArray; I: Integer; Mode: string;
begin
  Result := TAppSettings.Create;
  if not FileExists(AppFile(SettingsName)) then Exit;
  try
    Obj := ReadObject(AppFile(SettingsName));
    try
      Mode := Obj.Get('mode', 'daily');
      if Mode = 'three-hours' then Result.Mode := cmThreeHours
      else if Mode <> 'daily' then raise EReadError.Create(PhotoText('Неизвестный режим смены обоев'));
      Result.AutoEnabled := Obj.Get('auto_enabled', False);
      Result.RandomFromAll := Obj.Get('random_from_all', False);
      Arr := Obj.Arrays['folders'];
      for I := 0 to Arr.Count - 1 do Result.Folders.Add(Arr.Strings[I]);
    finally
      Obj.Free;
    end;
  except
    Result.Free;
    raise;
  end;
end;

procedure SaveSettings(Settings: TAppSettings);
var Obj: TJSONObject; Arr: TJSONArray; I: Integer;
begin
  Obj := TJSONObject.Create;
  try
    Obj.Add('version', 1);
    if Settings.Mode = cmDaily then Obj.Add('mode', 'daily')
    else Obj.Add('mode', 'three-hours');
    Obj.Add('auto_enabled', Settings.AutoEnabled);
    Obj.Add('random_from_all', Settings.RandomFromAll);
    Arr := TJSONArray.Create;
    Obj.Add('folders', Arr);
    for I := 0 to Settings.Folders.Count - 1 do Arr.Add(Settings.Folders[I]);
    AtomicWriteText(AppFile(SettingsName), Obj.FormatJSON);
  finally
    Obj.Free;
  end;
end;

function LoadState: TAppState;
var Obj: TJSONObject;
begin
  Result := EmptyState;
  if not FileExists(AppFile(StateName)) then Exit;
  Obj := ReadObject(AppFile(StateName));
  try
    Result.LastSuccessUTC := Obj.Get('last_success_utc', 0.0);
    Result.LastSessionUTC := Obj.Get('last_session_utc', 0.0);
    Result.LastLocalDay := Obj.Get('last_local_day', '');
    Result.LastSource := Obj.Get('last_source', '');
    Result.WallpaperSlot := Obj.Get('wallpaper_slot', 0);
    if (Result.WallpaperSlot < 0) or (Result.WallpaperSlot > 1) then
      raise EReadError.Create(PhotoText('Неверное состояние рабочего изображения'));
  finally
    Obj.Free;
  end;
end;

procedure SaveState(const State: TAppState);
var Obj: TJSONObject;
begin
  Obj := TJSONObject.Create;
  try
    Obj.Add('version', 1);
    Obj.Add('last_success_utc', State.LastSuccessUTC);
    Obj.Add('last_session_utc', State.LastSessionUTC);
    Obj.Add('last_local_day', State.LastLocalDay);
    Obj.Add('last_source', State.LastSource);
    Obj.Add('wallpaper_slot', State.WallpaperSlot);
    AtomicWriteText(AppFile(StateName), Obj.FormatJSON);
  finally
    Obj.Free;
  end;
end;

procedure SaveIndex(const FileName: string; Index: TPhotoIndex;
  OnProgress: TIndexSaveProgress);
var
  Stream: TFileStream;
  Buffer: array[0..65535] of AnsiChar;
  Used, Saved, D, I: Integer;
  Entries: TIntegerArray;
  P: TPhoto;
  Temp: string;

  procedure NotifyProgress;
  var Cancel: Boolean;
  begin
    if not Assigned(OnProgress) then Exit;
    Cancel := False;
    OnProgress(Saved, Index.Count, Cancel);
    if Cancel then raise EAbort.Create(PhotoText('Сохранение индекса отменено'));
  end;

  procedure Flush;
  begin
    if Used = 0 then Exit;
    Stream.WriteBuffer(Buffer[0], Used);
    Used := 0;
  end;

  procedure WriteText(const Text: string);
  var Offset, N: Integer;
  begin
    Offset := 1;
    while Offset <= Length(Text) do
    begin
      N := Length(Text) - Offset + 1;
      if N > SizeOf(Buffer) - Used then N := SizeOf(Buffer) - Used;
      Move(Text[Offset], Buffer[Used], N);
      Inc(Used, N);
      Inc(Offset, N);
      if Used = SizeOf(Buffer) then Flush;
    end;
  end;

begin
  { Stream directly through a fixed buffer. Delphi 7's TStringStream would
    repeatedly resize one large string, and a JSON tree duplicates every photo. }
  Used := 0;
  Saved := 0;
  NotifyProgress;
  Temp := FileName + '.tmp';
  try
    Stream := TFileStream.Create(Temp, fmCreate);
    try
      WriteText('{"version":2,"indexed_at":' + JSONStringLiteral(Index.IndexedAt) +
        ',"total":' + IntToStr(Index.Count) +
        ',"found":' + IntToStr(Index.FoundCount) +
        ',"without_date":' + IntToStr(Index.UndatedCount) +
        ',"errors":' + IntToStr(Index.ErrorCount) + ',"days":[' + #13#10);
      for D := 1 to CalendarDays do
      begin
        if D > 1 then WriteText(',' + #13#10);
        WriteText('{"day_month":' + JSONStringLiteral(FormatDateTime('dd.mm', CalendarDate(D))) +
          ',"count":' + IntToStr(Index.DayCount(D)) + ',"photos":[');
        Entries := Index.DayItems(D);
        for I := 0 to High(Entries) do
        begin
          if I > 0 then WriteText(',' + #13#10);
          P := Index.PhotoAt(Entries[I]);
          WriteText('{"path":' + JSONStringLiteral(P.FileName) +
            ',"taken_at":' + JSONStringLiteral(CaptureDateText(P.TakenAt)) +
            ',"orientation":' + IntToStr(P.Orientation) + '}');
          Inc(Saved);
          if Saved mod 128 = 0 then NotifyProgress;
        end;
        WriteText(']}');
      end;
      WriteText(#13#10 + '],"undated":[');
      Entries := Index.UndatedItems;
      for I := 0 to High(Entries) do
      begin
        if I > 0 then WriteText(',' + #13#10);
        P := Index.PhotoAt(Entries[I]);
        WriteText('{"path":' + JSONStringLiteral(P.FileName) +
          ',"orientation":' + IntToStr(P.Orientation) + '}');
        Inc(Saved);
        if Saved mod 128 = 0 then NotifyProgress;
      end;
      WriteText(']}' + #13#10);
      NotifyProgress;
      Flush;
      {$IFDEF WINDOWS}
      if not FlushFileBuffers(Stream.Handle) then RaiseLastOSError;
      {$ENDIF}
    finally
      Stream.Free;
    end;
    { Check again after disk flush, before publishing the completed file. }
    NotifyProgress;
    ReplaceFileAtomically(Temp, FileName);
  finally
    if FileExists(Temp) then SysUtils.DeleteFile(Temp);
  end;
end;

function LoadIndex(const FileName: string): TPhotoIndex;
var Root, Group, Item: TJSONObject; Days, Photos: TJSONArray;
  D, I, Version: Integer; P: TPhoto; Seen: TStringList; Key: string;

  procedure AddLoadedPhoto;
  begin
    if P.FileName = '' then raise EReadError.Create(PhotoText('Неверный путь в индексе'));
    P.Orientation := Item.Get('orientation', 1);
    Key := NormalizedPath(P.FileName);
    if Seen.IndexOf(Key) >= 0 then raise EReadError.Create(PhotoText('Повторный путь в индексе'));
    Seen.Add(Key);
    Result.Add(P);
  end;

begin
  Result := TPhotoIndex.Create;
  if not FileExists(FileName) then Exit;
  try
    Root := ReadObject(FileName, 2);
    Seen := TStringList.Create;
    try
      Seen.Sorted := True;
      Seen.CaseSensitive := True;
      Version := Root.Get('version', 0);
      Result.IndexedAt := Root.Get('indexed_at', '');
      Result.FoundCount := Root.Get('found', 0);
      Result.ErrorCount := Root.Get('errors', 0);
      Days := Root.Arrays['days'];
      if Days.Count <> CalendarDays then raise EReadError.Create(PhotoText('В индексе должно быть 366 дат'));
      for D := 0 to Days.Count - 1 do
      begin
        Group := Days.Objects[D];
        if Group.Get('day_month', '') <> FormatDateTime('dd.mm', CalendarDate(D + 1)) then
          raise EReadError.Create(PhotoText('Неверный порядок дат в индексе'));
        Photos := Group.Arrays['photos'];
        if Group.Get('count', -1) <> Photos.Count then raise EReadError.Create(PhotoText('Неверный счётчик фото'));
        for I := 0 to Photos.Count - 1 do
        begin
          Item := Photos.Objects[I];
          P.FileName := Item.Get('path', '');
          P.HasDate := True;
          if (P.FileName = '') or not ParseCaptureDate(Item.Get('taken_at', ''), P.TakenAt) then
            raise EReadError.Create(PhotoText('Неверная дата или путь в индексе'));
          if DateCalendarDay(P.TakenAt) <> D + 1 then raise EReadError.Create(PhotoText('Фото записано в неверную дату'));
          AddLoadedPhoto;
        end;
      end;
      if Version >= 2 then
      begin
        Photos := Root.Arrays['undated'];
        if Root.Get('without_date', -1) <> Photos.Count then
          raise EReadError.Create(PhotoText('Неверный счётчик изображений без даты'));
        for I := 0 to Photos.Count - 1 do
        begin
          Item := Photos.Objects[I];
          P.FileName := Item.Get('path', '');
          P.HasDate := False;
          P.TakenAt := 0;
          if Item.Get('taken_at', '') <> '' then
            raise EReadError.Create(PhotoText('В списке без даты обнаружена дата съёмки'));
          AddLoadedPhoto;
        end;
      end;
      { Version 1 counted skipped files in without_date but stored no entries. }
      if Root.Get('total', -1) <> Result.Count then raise EReadError.Create(PhotoText('Неверное общее число фото'));
    finally
      Seen.Free;
      Root.Free;
    end;
  except
    Result.Free;
    raise;
  end;
end;

end.
