unit PhotoStorage;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, fpjson, jsonparser, PhotoCore;

const
  SettingsName = 'settings.json';
  IndexName = 'photo-index.json';
  StateName = 'state.json';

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
procedure SaveIndex(const FileName: string; Index: TPhotoIndex);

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
  if not MoveFileExW(PWideChar(UTF8Decode(TemporaryFile)),
    PWideChar(UTF8Decode(FileName)), MOVEFILE_REPLACE_EXISTING or $00000008 {WRITE_THROUGH}) then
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
    if Stream.Size > High(Integer) then raise EReadError.Create(UTF8String('Файл слишком большой'));
    SetLength(Result, Stream.Size);
    if Length(Result) > 0 then Stream.ReadBuffer(Result[1], Length(Result));
  finally
    Stream.Free;
  end;
end;

function ReadObject(const FileName: string): TJSONObject;
var Data: TJSONData;
begin
  Data := GetJSON(ReadTextFile(FileName));
  if Data.JSONType <> jtObject then
  begin
    Data.Free;
    raise EReadError.Create(UTF8String('Ожидался объект JSON: ') + FileName);
  end;
  Result := TJSONObject(Data);
  if Result.Get('version', 0) <> 1 then
  begin
    Result.Free;
    raise EReadError.Create(UTF8String('Неизвестная версия файла: ') + FileName);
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
      else if Mode <> 'daily' then raise EReadError.Create(UTF8String('Неизвестный режим смены обоев'));
      Result.AutoEnabled := Obj.Get('auto_enabled', False);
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
  Result := Default(TAppState);
  if not FileExists(AppFile(StateName)) then Exit;
  Obj := ReadObject(AppFile(StateName));
  try
    Result.LastSuccessUTC := Obj.Get('last_success_utc', 0.0);
    Result.LastSessionUTC := Obj.Get('last_session_utc', 0.0);
    Result.LastLocalDay := Obj.Get('last_local_day', '');
    Result.LastSource := Obj.Get('last_source', '');
    Result.WallpaperSlot := Obj.Get('wallpaper_slot', 0);
    if (Result.WallpaperSlot < 0) or (Result.WallpaperSlot > 1) then
      raise EReadError.Create(UTF8String('Неверное состояние рабочего изображения'));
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

procedure SaveIndex(const FileName: string; Index: TPhotoIndex);
var Root, Group, Item: TJSONObject; Days, Photos: TJSONArray;
  D, I: Integer; Entries: TIntegerArray; P: TPhoto;
begin
  Root := TJSONObject.Create;
  try
    Root.Add('version', 1);
    Root.Add('indexed_at', Index.IndexedAt);
    Root.Add('total', Index.Count);
    Root.Add('found', Index.FoundCount);
    Root.Add('without_date', Index.NoDateCount);
    Root.Add('errors', Index.ErrorCount);
    Days := TJSONArray.Create;
    Root.Add('days', Days);
    for D := 1 to CalendarDays do
    begin
      Group := TJSONObject.Create;
      Days.Add(Group);
      Group.Add('day_month', FormatDateTime('dd.mm', CalendarDate(D)));
      Group.Add('count', Index.DayCount(D));
      Photos := TJSONArray.Create;
      Group.Add('photos', Photos);
      Entries := Index.DayItems(D);
      for I := 0 to High(Entries) do
      begin
        P := Index.PhotoAt(Entries[I]);
        Item := TJSONObject.Create;
        Photos.Add(Item);
        Item.Add('path', P.FileName);
        Item.Add('taken_at', CaptureDateText(P.TakenAt));
        Item.Add('orientation', P.Orientation);
      end;
    end;
    AtomicWriteText(FileName, Root.FormatJSON);
  finally
    Root.Free;
  end;
end;

function LoadIndex(const FileName: string): TPhotoIndex;
var Root, Group, Item: TJSONObject; Days, Photos: TJSONArray;
  D, I: Integer; P: TPhoto; Seen: TStringList; Key: string;
begin
  Result := TPhotoIndex.Create;
  if not FileExists(FileName) then Exit;
  try
    Root := ReadObject(FileName);
    Seen := TStringList.Create;
    try
      Seen.Sorted := True;
      Seen.CaseSensitive := True;
      Result.IndexedAt := Root.Get('indexed_at', '');
      Result.FoundCount := Root.Get('found', 0);
      Result.NoDateCount := Root.Get('without_date', 0);
      Result.ErrorCount := Root.Get('errors', 0);
      Days := Root.Arrays['days'];
      if Days.Count <> CalendarDays then raise EReadError.Create(UTF8String('В индексе должно быть 366 дат'));
      for D := 0 to Days.Count - 1 do
      begin
        Group := Days.Objects[D];
        if Group.Get('day_month', '') <> FormatDateTime('dd.mm', CalendarDate(D + 1)) then
          raise EReadError.Create(UTF8String('Неверный порядок дат в индексе'));
        Photos := Group.Arrays['photos'];
        if Group.Get('count', -1) <> Photos.Count then raise EReadError.Create(UTF8String('Неверный счётчик фото'));
        for I := 0 to Photos.Count - 1 do
        begin
          Item := Photos.Objects[I];
          P.FileName := Item.Get('path', '');
          if (P.FileName = '') or not ParseCaptureDate(Item.Get('taken_at', ''), P.TakenAt) then
            raise EReadError.Create(UTF8String('Неверная дата или путь в индексе'));
          if DateCalendarDay(P.TakenAt) <> D + 1 then raise EReadError.Create(UTF8String('Фото записано в неверную дату'));
          P.Orientation := Item.Get('orientation', 1);
          Key := NormalizedPath(P.FileName);
          if Seen.IndexOf(Key) >= 0 then raise EReadError.Create(UTF8String('Повторный путь в индексе'));
          Seen.Add(Key);
          Result.Add(P);
        end;
      end;
      if Root.Get('total', -1) <> Result.Count then raise EReadError.Create(UTF8String('Неверное общее число фото'));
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
