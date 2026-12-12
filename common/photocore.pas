unit PhotoCore;

{$I photocompiler.inc}

interface

uses PhotoCompat, Classes, SysUtils, DateUtils;

const
  CalendarDays = 366;
  ThreeHours = 3.0 / 24.0;

type
  TPhotoBytes = array of Byte;
  TChangeMode = (cmDaily, cmThreeHours);
  TRunReason = (rrManual, rrSession, rrCheck);
  TPhoto = record
    FileName: string;
    TakenAt: TDateTime;
    HasDate: Boolean;
    Orientation: Integer;
  end;
  TIntegerArray = array of Integer;
  TPhotoArray = array of TPhoto;
  TAppState = record
    LastSuccessUTC: TDateTime;
    LastLocalDay: string;
    LastSource: string;
    LastSessionUTC: TDateTime;
    WallpaperSlot: Integer;
  end;
  TAppSettings = class
  public
    Folders: TStringList;
    Mode: TChangeMode;
    AutoEnabled: Boolean;
    RandomFromAll: Boolean;
    constructor Create;
    destructor Destroy; override;
  end;
  TPhotoIndex = class
  private
    FPhotos: TPhotoArray;
    FCount: Integer;
    FBuckets: array[0..CalendarDays] of TIntegerArray;
    FBucketCount: array[0..CalendarDays] of Integer;
    function GetUndatedCount: Integer;
    function GetDatedCount: Integer;
    procedure ShuffleCandidates(var Items: TIntegerArray; const LastSource: string);
  public
    IndexedAt: string;
    FoundCount, ErrorCount: Integer;
    procedure Add(const Photo: TPhoto);
    function PhotoAt(N: Integer): TPhoto;
    function DayCount(Day: Integer): Integer;
    function DayItems(Day: Integer): TIntegerArray;
    function UndatedItems: TIntegerArray;
    function AllCandidates(const LastSource: string): TIntegerArray;
    function CandidatesForDistance(Today: TDateTime; Distance: Integer;
      const LastSource: string): TIntegerArray;
    property Count: Integer read FCount;
    property UndatedCount: Integer read GetUndatedCount;
    property DatedCount: Integer read GetDatedCount;
  end;

function CalendarDay(Month, Day: Word): Integer;
function DateCalendarDay(Value: TDateTime): Integer;
function CalendarDate(Day: Integer): TDateTime;
function DayDistance(A, B: Integer): Integer;
function ParseCaptureDate(const Text: string; out Value: TDateTime): Boolean;
function CaptureDateText(Value: TDateTime): string;
function PhotoCaption(const Photo: TPhoto): string;
function LocalDayText(Value: TDateTime): string;
function ShouldChange(Mode: TChangeMode; Reason: TRunReason;
  const State: TAppState; LocalNow, UTCNow: TDateTime): Boolean;
function NormalizedPath(const Path: string): string;

function EmptyState: TAppState;

implementation

function EmptyState: TAppState;
begin
  Result.LastSuccessUTC := 0;
  Result.LastSessionUTC := 0;
  Result.LastLocalDay := '';
  Result.LastSource := '';
  Result.WallpaperSlot := 0;
end;

constructor TAppSettings.Create;
begin
  inherited Create;
  Folders := TStringList.Create;
  Mode := cmDaily;
  AutoEnabled := False;
  RandomFromAll := False;
end;

destructor TAppSettings.Destroy;
begin
  Folders.Free;
  inherited Destroy;
end;

function NormalizedPath(const Path: string): string;
begin
  Result := ExcludeTrailingPathDelimiter(ExpandFileName(Path));
  {$IFDEF WINDOWS}Result := LowerCase(Result);{$ENDIF}
end;

function CalendarDay(Month, Day: Word): Integer;
begin
  Result := Trunc(EncodeDate(2000, Month, Day) - EncodeDate(2000, 1, 1)) + 1;
end;

function DateCalendarDay(Value: TDateTime): Integer;
var Y, M, D: Word;
begin
  DecodeDate(Value, Y, M, D);
  Result := CalendarDay(M, D);
end;

function CalendarDate(Day: Integer): TDateTime;
begin
  if (Day < 1) or (Day > CalendarDays) then
    raise ERangeError.Create(PhotoText('Неверный день календаря'));
  Result := EncodeDate(2000, 1, 1) + Day - 1;
end;

function DayDistance(A, B: Integer): Integer;
begin
  Result := Abs(A - B);
  if Result > CalendarDays div 2 then Result := CalendarDays - Result;
end;

function ParseCaptureDate(const Text: string; out Value: TDateTime): Boolean;
var Y, M, D, H, N, S, I: Integer; Dt, Tm: TDateTime;
begin
  Result := False;
  Value := 0;
  if Length(Text) < 19 then Exit;
  if not (Text[5] in [':', '-']) or (Text[8] <> Text[5]) or
    not (Text[11] in [' ', 'T']) or (Text[14] <> ':') or (Text[17] <> ':') then Exit;
  for I := 1 to 19 do
    if not (I in [5, 8, 11, 14, 17]) and not (Text[I] in ['0'..'9']) then Exit;
  Y := StrToInt(Copy(Text, 1, 4));
  M := StrToInt(Copy(Text, 6, 2));
  D := StrToInt(Copy(Text, 9, 2));
  H := StrToInt(Copy(Text, 12, 2));
  N := StrToInt(Copy(Text, 15, 2));
  S := StrToInt(Copy(Text, 18, 2));
  if not TryEncodeDate(Y, M, D, Dt) or not TryEncodeTime(H, N, S, 0, Tm) then Exit;
  Value := Dt + Tm;
  Result := True;
end;

function CaptureDateText(Value: TDateTime): string;
begin
  Result := FormatDateTime('yyyy-mm-dd"T"hh:nn:ss', Value);
end;

function PhotoCaption(const Photo: TPhoto): string;
begin
  if Photo.HasDate then Result := FormatDateTime('dd.mm.yyyy', Photo.TakenAt)
  else Result := PhotoText('Без даты');
  Result := Result + PhotoText(' · ') +
    ExtractFileName(ExcludeTrailingPathDelimiter(ExtractFilePath(Photo.FileName)));
end;

function LocalDayText(Value: TDateTime): string;
begin
  Result := FormatDateTime('yyyy-mm-dd', Value);
end;

function ShouldChange(Mode: TChangeMode; Reason: TRunReason;
  const State: TAppState; LocalNow, UTCNow: TDateTime): Boolean;
var Recent: TDateTime;
begin
  if Reason = rrManual then begin Result := True; Exit; end;
  if State.LastSuccessUTC = 0 then begin Result := True; Exit; end;
  if Mode = cmDaily then begin Result := State.LastLocalDay <> LocalDayText(LocalNow); Exit; end;
  if Reason = rrSession then
  begin
    { The unlock check can win a race with a delayed resume notification. }
    Recent := State.LastSuccessUTC;
    if State.LastSessionUTC > Recent then Recent := State.LastSessionUTC;
    begin Result := (UTCNow < Recent) or (UTCNow - Recent >= 10 / SecsPerDay); Exit; end;
  end;
  Result := (UTCNow < State.LastSuccessUTC) or
    (UTCNow - State.LastSuccessUTC >= ThreeHours - 1 / SecsPerDay);
end;

procedure TPhotoIndex.Add(const Photo: TPhoto);
var Day, N: Integer;
begin
  if (Photo.FileName = '') or (Photo.Orientation < 1) or (Photo.Orientation > 8) then
    raise EConvertError.Create(PhotoText('Некорректная запись фотографии'));
  if Photo.HasDate then Day := DateCalendarDay(Photo.TakenAt) else Day := 0;
  if FCount = Length(FPhotos) then SetLength(FPhotos, FCount + FCount div 2 + 256);
  FPhotos[FCount] := Photo;
  if not Photo.HasDate then FPhotos[FCount].TakenAt := 0;
  N := FBucketCount[Day];
  if N = Length(FBuckets[Day]) then SetLength(FBuckets[Day], N + N div 2 + 16);
  FBuckets[Day][N] := FCount;
  Inc(FBucketCount[Day]);
  Inc(FCount);
end;

function TPhotoIndex.PhotoAt(N: Integer): TPhoto;
begin
  if (N < 0) or (N >= FCount) then raise ERangeError.Create(PhotoText('Неверный номер фото'));
  Result := FPhotos[N];
end;

function TPhotoIndex.DayCount(Day: Integer): Integer;
begin
  if (Day < 1) or (Day > CalendarDays) then raise ERangeError.Create(PhotoText('Неверный день'));
  Result := FBucketCount[Day];
end;

function TPhotoIndex.DayItems(Day: Integer): TIntegerArray;
begin
  Result := Copy(FBuckets[Day], 0, DayCount(Day));
end;

function TPhotoIndex.GetUndatedCount: Integer;
begin
  Result := FBucketCount[0];
end;

function TPhotoIndex.GetDatedCount: Integer;
begin
  Result := FCount - UndatedCount;
end;

function TPhotoIndex.UndatedItems: TIntegerArray;
begin
  Result := Copy(FBuckets[0], 0, UndatedCount);
end;

function TPhotoIndex.CandidatesForDistance(Today: TDateTime; Distance: Integer;
  const LastSource: string): TIntegerArray;
var Target, D, I, K, N: Integer;
begin
  Result := nil;
  Target := DateCalendarDay(Today);
  N := 0;
  for D := 1 to CalendarDays do
    if DayDistance(D, Target) = Distance then Inc(N, FBucketCount[D]);
  SetLength(Result, N);
  K := 0;
  for D := 1 to CalendarDays do
    if DayDistance(D, Target) = Distance then
      for I := 0 to FBucketCount[D] - 1 do
      begin
        Result[K] := FBuckets[D][I];
        Inc(K);
      end;
  ShuffleCandidates(Result, LastSource);
end;

function TPhotoIndex.AllCandidates(const LastSource: string): TIntegerArray;
var I: Integer;
begin
  { One entry per photo, so days with fewer photos are not overrepresented. }
  SetLength(Result, FCount);
  for I := 0 to FCount - 1 do Result[I] := I;
  ShuffleCandidates(Result, LastSource);
end;

procedure TPhotoIndex.ShuffleCandidates(var Items: TIntegerArray; const LastSource: string);
var I, J, N, Temp: Integer;
begin
  N := Length(Items);
  for I := N - 1 downto 1 do
  begin
    J := Random(I + 1);
    Temp := Items[I]; Items[I] := Items[J]; Items[J] := Temp;
  end;
  { Keep the previous image as a fallback if every other file is unavailable. }
  for I := 0 to N - 2 do
    if SameFileName(FPhotos[Items[I]].FileName, LastSource) then
    begin
      Temp := Items[I]; Items[I] := Items[N - 1]; Items[N - 1] := Temp;
      Break;
    end;
end;

end.
