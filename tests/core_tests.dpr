program CoreTests;

{$APPTYPE CONSOLE}
{$I ..\common\photocompiler.inc}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  PhotoCompat, PhotoJSON, Classes, SysUtils, DateUtils, PhotoCore, PhotoExif, PhotoStorage,
  PhotoIndexer, PhotoScheduleXML;

var Passed: Integer = 0; WorkDir: string;

procedure Check(Value: Boolean; const Name: string);
begin
  if not Value then raise Exception.Create('FAIL: ' + Name);
  Inc(Passed);
  WriteLn('PASS: ', Name);
end;

procedure MakeExif(const FileName, Capture: string; Little: Boolean;
  Orientation: Integer; InvalidOffset: Boolean = False; IncludeOriginal: Boolean = True);
var B: TPhotoBytes; S: TFileStream; I: Integer;
  procedure W16(P, V: Integer);
  begin
    if Little then begin B[P] := V and 255; B[P + 1] := (V shr 8) and 255; end
    else begin B[P] := (V shr 8) and 255; B[P + 1] := V and 255; end;
  end;
  procedure W32(P: Integer; V: LongWord);
  var K: Integer;
  begin
    for K := 0 to 3 do
      if Little then B[P + K] := (V shr (8 * K)) and 255
      else B[P + K] := (V shr (8 * (3 - K))) and 255;
  end;
begin
  SetLength(B, 90);
  B[0] := $FF; B[1] := $D8; B[2] := $FF; B[3] := $E1;
  B[4] := 0; B[5] := 84;
  B[6] := Ord('E'); B[7] := Ord('x'); B[8] := Ord('i'); B[9] := Ord('f');
  if Little then begin B[12] := Ord('I'); B[13] := Ord('I'); end
  else begin B[12] := Ord('M'); B[13] := Ord('M'); end;
  W16(14, 42); W32(16, 8);
  W16(20, 2);
  W16(22, $0112); W16(24, 3); W32(26, 1); W16(30, Orientation);
  W16(34, $8769); W16(36, 4); W32(38, 1); W32(42, 38);
  W16(50, 1);
  if IncludeOriginal then W16(52, $9003) else W16(52, $9004);
  W16(54, 2); W32(56, 20);
  if InvalidOffset then W32(60, $FFFFFFFE) else W32(60, 56);
  for I := 1 to 19 do B[67 + I] := Ord(Capture[I]);
  B[88] := $FF; B[89] := $D9;
  S := TFileStream.Create(FileName, fmCreate);
  try S.WriteBuffer(B[0], Length(B)); finally S.Free; end;
end;

procedure MakePNG(const FileName, Capture: string; Little: Boolean;
  Orientation: Integer; IncludeExif: Boolean = True; AfterPixels: Boolean = False;
  IncludeOriginal: Boolean = True; InvalidOffset: Boolean = False;
  BadCRC: Boolean = False);
const
  Signature: array[0..7] of Byte = ($89, $50, $4E, $47, $0D, $0A, $1A, $0A);
  Pixels: array[0..12] of Byte = ($78, $9C, $63, $F8, $CF, $C0, $D0, $00, $00, $04, $81, $01, $80);
var Stream: TFileStream; Tiff, Header, Data: TPhotoBytes;
  procedure BE32(Value: LongWord);
  var B: array[0..3] of Byte;
  begin
    B[0] := (Value shr 24) and 255; B[1] := (Value shr 16) and 255;
    B[2] := (Value shr 8) and 255; B[3] := Value and 255;
    Stream.WriteBuffer(B, 4);
  end;
  procedure Chunk(const Name: AnsiString; const Bytes: array of Byte; Corrupt: Boolean);
  var CRC: LongWord; J, Bit: Integer; Value: Byte;
  begin
    BE32(Length(Bytes));
    Stream.WriteBuffer(Name[1], 4);
    if Length(Bytes) > 0 then Stream.WriteBuffer(Bytes[0], Length(Bytes));
    CRC := $FFFFFFFF;
    for J := 0 to Length(Bytes) + 3 do
    begin
      if J < 4 then Value := Ord(Name[J + 1]) else Value := Bytes[J - 4];
      CRC := CRC xor Value;
      for Bit := 1 to 8 do
        if (CRC and 1) <> 0 then CRC := (CRC shr 1) xor $EDB88320
        else CRC := CRC shr 1;
    end;
    CRC := CRC xor $FFFFFFFF;
    if Name = 'IEND' then Check(CRC = $AE426082, 'fixture uses standard PNG CRC');
    if Corrupt then CRC := CRC xor 1;
    BE32(CRC);
  end;
begin
  MakeExif(FileName, Capture, Little, Orientation, InvalidOffset, IncludeOriginal);
  Stream := TFileStream.Create(FileName, fmOpenRead);
  try
    Stream.Position := 12;
    SetLength(Tiff, 76);
    Stream.ReadBuffer(Tiff[0], Length(Tiff));
  finally Stream.Free; end;
  Stream := TFileStream.Create(FileName, fmCreate);
  try
    Stream.WriteBuffer(Signature, SizeOf(Signature));
    SetLength(Header, 13);
    Header[3] := 1; Header[7] := 1; Header[8] := 8; Header[9] := 6;
    Chunk('IHDR', Header, False);
    { Valid modification time must never substitute for DateTimeOriginal. }
    SetLength(Data, 7);
    Data[0] := 7; Data[1] := 234; Data[2] := 12; Data[3] := 12;
    Chunk('tIME', Data, False);
    if IncludeExif and not AfterPixels then Chunk('eXIf', Tiff, BadCRC);
    Chunk('IDAT', Pixels, False);
    if IncludeExif and AfterPixels then Chunk('eXIf', Tiff, BadCRC);
    SetLength(Data, 0);
    Chunk('IEND', Data, False);
  finally Stream.Free; end;
end;

procedure TestPNGExif;
var D: TDateTime; O, I: Integer; FileName: string;
  Stream: TFileStream; B: Byte; Before: string;
begin
  FileName := WorkDir + 'fixture.png';
  for I := 1 to 8 do
  begin
    MakePNG(FileName, '2018:08:15 13:14:15', True, I);
    Before := ReadTextFile(FileName);
    Check(ReadPhotoExif(FileName, D, O) and (O = I) and
      (CaptureDateText(D) = '2018-08-15T13:14:15'), 'PNG EXIF orientation ' + IntToStr(I));
    Check(ReadTextFile(FileName) = Before, 'PNG original is not modified');
  end;
  MakePNG(FileName, '2020:02:29 00:00:00', False, 6);
  Check(ReadPhotoExif(FileName, D, O) and (O = 6) and
    (LocalDayText(D) = '2020-02-29'), 'PNG big endian EXIF and leap day');
  MakePNG(FileName, '2018:08:15 13:14:15', True, 1, True, True);
  Check(ReadPhotoExif(FileName, D, O) and (LocalDayText(D) = '2018-08-15'),
    'PNG EXIF after IDAT is found');
  MakePNG(FileName, '2018:08:15 13:14:15', True, 1, False);
  Check(not ReadPhotoExif(FileName, D, O), 'PNG without EXIF is skipped despite tIME');
  MakePNG(FileName, '2018:08:15 13:14:15', True, 1, True, False, False);
  Check(not ReadPhotoExif(FileName, D, O), 'PNG CreateDate is not a capture-date fallback');
  MakePNG(FileName, '2018:08:15 13:14:15', True, 1, True, False, True, True);
  Check(not ReadPhotoExif(FileName, D, O), 'PNG out of bounds TIFF offset is skipped');
  MakePNG(FileName, '2019:02:29 00:00:00', True, 1);
  Check(not ReadPhotoExif(FileName, D, O), 'PNG invalid capture date is skipped');
  MakePNG(FileName, '2018:08:15 13:14:15', True, 1, True, False, True, False, True);
  Check(not ReadPhotoExif(FileName, D, O), 'PNG damaged EXIF CRC is rejected');
  MakePNG(FileName, '2018:08:15 13:14:15', True, 1);
  Stream := TFileStream.Create(FileName, fmOpenReadWrite);
  try Stream.Size := 65; finally Stream.Free; end;
  Check(not ReadPhotoExif(FileName, D, O), 'PNG truncated metadata is skipped');
  MakePNG(FileName, '2018:08:15 13:14:15', True, 1);
  Stream := TFileStream.Create(FileName, fmOpenReadWrite);
  try
    Stream.Position := 52; { eXIf length after signature, IHDR and tIME }
    B := $FF; Stream.WriteBuffer(B, 1);
  finally Stream.Free; end;
  Check(not ReadPhotoExif(FileName, D, O), 'PNG chunk length cannot overflow');
  MakePNG(FileName, '2018:08:15 13:14:15', True, 1);
  Stream := TFileStream.Create(FileName, fmOpenReadWrite);
  try
    Stream.Position := 52;
    B := 1; Stream.WriteBuffer(B, 1);
    B := 0; Stream.WriteBuffer(B, 1); Stream.WriteBuffer(B, 1);
    B := 1; Stream.WriteBuffer(B, 1);
    Stream.Size := 60 + 16 * 1024 * 1024 + 1 + 4;
  finally Stream.Free; end;
  Check(not ReadPhotoExif(FileName, D, O), 'PNG EXIF allocation is bounded');
  MakePNG(FileName, '2018:08:15 13:14:15', True, 1);
  Stream := TFileStream.Create(FileName, fmOpenReadWrite);
  try Stream.Position := 7; B := 0; Stream.WriteBuffer(B, 1); finally Stream.Free; end;
  Check(not ReadPhotoExif(FileName, D, O), 'PNG signature must match in full');
  DeleteFile(FileName);
end;

procedure TestExif;
var D: TDateTime; O, I: Integer; FileName: string;
begin
  FileName := WorkDir + 'fixture.jpg';
  for I := 1 to 8 do
  begin
    MakeExif(FileName, '2018:08:15 13:14:15', True, I);
    Check(ReadPhotoExif(FileName, D, O) and (O = I) and
      (CaptureDateText(D) = '2018-08-15T13:14:15'), 'little endian EXIF orientation ' + IntToStr(I));
  end;
  MakeExif(FileName, '2020:02:29 00:00:00', False, 6);
  Check(ReadPhotoExif(FileName, D, O) and (O = 6) and
    (LocalDayText(D) = '2020-02-29'), 'big endian EXIF and leap day');
  MakeExif(FileName, '2019:02:29 00:00:00', True, 1);
  Check(not ReadPhotoExif(FileName, D, O), 'invalid capture date skipped');
  MakeExif(FileName, '0000:00:00 00:00:00', True, 1);
  Check(not ReadPhotoExif(FileName, D, O), 'zero EXIF date skipped');
  MakeExif(FileName, '2020:02:29 00:00:00', True, 1, True);
  Check(not ReadPhotoExif(FileName, D, O), 'out of bounds EXIF offset skipped');
  MakeExif(FileName, '2020:02:29 00:00:00', True, 1, False, False);
  Check(not ReadPhotoExif(FileName, D, O), 'CreateDate is not a DateTimeOriginal fallback');
  AtomicWriteText(FileName, 'not a JPEG');
  Check(not ReadPhotoExif(FileName, D, O), 'unsupported image signature rejected');
  DeleteFile(FileName);
end;

procedure TestSelectionAndStorage;
var Index, Loaded: TPhotoIndex; P: TPhoto; Candidates: TIntegerArray;
  FileName: string; D: TDateTime;
begin
  Check(CalendarDay(2, 29) = 60, '366 day calendar includes February 29');
  Check(CalendarDay(12, 31) = 366, 'last day in calendar');
  Check(DayDistance(CalendarDay(12, 31), CalendarDay(1, 1)) = 1, 'nearest day wraps New Year');
  Check(not ParseCaptureDate('2024-01-01T25:00:00', D), 'invalid capture time');
  Index := TPhotoIndex.Create;
  try
    P.HasDate := True;
    P.Orientation := 1;
    P.FileName := WorkDir + 'before.jpg'; P.TakenAt := EncodeDate(2018, 12, 31); Index.Add(P);
    P.FileName := WorkDir + 'after.jpg'; P.TakenAt := EncodeDate(2022, 1, 2); Index.Add(P);
    P.FileName := WorkDir + 'leap.jpg'; P.TakenAt := EncodeDate(2020, 2, 29); Index.Add(P);
    Candidates := Index.CandidatesForDistance(EncodeDate(2026, 1, 1), 0, '');
    Check(Length(Candidates) = 0, 'no exact date candidates');
    Candidates := Index.CandidatesForDistance(EncodeDate(2026, 1, 1), 1, WorkDir + 'before.jpg');
    Check((Length(Candidates) = 2) and (Candidates[0] = 1) and (Candidates[1] = 0),
      'equal distance pools both days and avoids previous image');
    Candidates := Index.CandidatesForDistance(EncodeDate(2024, 2, 29), 0, '');
    Check((Length(Candidates) = 1) and (Candidates[0] = 2), 'capture year ignored');
    FileName := WorkDir + 'index.json';
    SaveIndex(FileName, Index);
    Loaded := LoadIndex(FileName);
    try
      Check((Loaded.Count = 3) and (Loaded.DayCount(60) = 1), 'index JSON round trip');
      Check(CaptureDateText(Loaded.PhotoAt(1).TakenAt) <> '', 'full capture date preserved');
    finally Loaded.Free; end;
    AtomicWriteText(FileName + '.tmp', 'incomplete new index');
    Loaded := LoadIndex(FileName);
    try Check(Loaded.Count = 3, 'unpublished temporary file cannot replace index'); finally Loaded.Free; end;
    DeleteFile(FileName + '.tmp');
    AtomicWriteText(FileName, '{"version":99}');
    try
      Loaded := LoadIndex(FileName);
      Loaded.Free;
      Check(False, 'unknown index version');
    except on E: EReadError do Check(True, 'unknown index version rejected'); end;
    DeleteFile(FileName);
  finally Index.Free; end;
end;

procedure TestManualCandidates;
var Index: TPhotoIndex; P: TPhoto; Items: TIntegerArray; Today: TDateTime;
begin
  Today := EncodeDate(2026, 11, 14);
  Index := TPhotoIndex.Create;
  try
    P.FileName := WorkDir + 'today.jpg';
    P.HasDate := True;
    P.TakenAt := EncodeDate(2018, 11, 14); P.Orientation := 1;
    Index.Add(P);
    Items := Index.CandidatesForDistance(Today, 0, P.FileName);
    Check((Length(Items) = 1) and (Items[0] = 0), 'the only photo today can replace itself');
    P.FileName := WorkDir + 'another.jpg';
    Index.Add(P);
    Items := Index.CandidatesForDistance(Today, 0, WorkDir + 'today.jpg');
    Check((Length(Items) = 2) and (Items[0] = 1), 'manual candidates prefer another photo of the same date');
    Items := Index.CandidatesForDistance(Today + 1, 1, WorkDir + 'today.jpg');
    Check((Length(Items) = 2) and (Items[0] = 1), 'manual fallback uses the same nearest-day pool');
  finally Index.Free; end;
end;

procedure TestAllCandidates;
const PhotoCount = 6;
var Index: TPhotoIndex; P: TPhoto; Items: TIntegerArray;
  Seen, FirstSeen: array[0..PhotoCount - 1] of Boolean;
  I, Trial: Integer; PreviousSeed: Int64;
  Valid, ReachedAll, LastIsFallback: Boolean;
begin
  PreviousSeed := RandSeed;
  RandSeed := 24680;
  Index := TPhotoIndex.Create;
  try
    Items := Index.AllCandidates('');
    Check(Length(Items) = 0, 'all-photo selection handles an empty index');
    P.FileName := WorkDir + 'random-0.jpg';
    P.HasDate := True;
    P.TakenAt := EncodeDate(2018, 11, 14); P.Orientation := 1;
    Index.Add(P);
    Items := Index.AllCandidates(P.FileName);
    Check((Length(Items) = 1) and (Items[0] = 0), 'all-photo selection can reuse the only photo');
    for I := 1 to PhotoCount - 1 do
    begin
      P.FileName := WorkDir + 'random-' + IntToStr(I) + '.jpg';
      if I < 4 then P.TakenAt := EncodeDate(2015 + I, 1, 1)
      else if I = 4 then P.TakenAt := EncodeDate(2020, 2, 29)
      else P.TakenAt := EncodeDate(2025, 12, 31);
      Index.Add(P);
    end;
    Items := Index.AllCandidates('');
    Check(Length(Items) = PhotoCount, 'all-photo selection includes every indexed photo across dates and years');
    FillChar(FirstSeen, SizeOf(FirstSeen), 0);
    Valid := True;
    for Trial := 1 to 200 do
    begin
      Items := Index.AllCandidates('');
      FillChar(Seen, SizeOf(Seen), 0);
      if Length(Items) <> PhotoCount then Valid := False;
      for I := 0 to High(Items) do
        if (Items[I] < 0) or (Items[I] >= PhotoCount) then Valid := False
        else if Seen[Items[I]] then Valid := False
        else Seen[Items[I]] := True;
      if (Length(Items) > 0) and (Items[0] >= 0) and (Items[0] < PhotoCount) then
        FirstSeen[Items[0]] := True;
    end;
    Check(Valid, 'all-photo candidates contain no duplicates or invalid positions');
    ReachedAll := True;
    for I := 0 to PhotoCount - 1 do ReachedAll := ReachedAll and FirstSeen[I];
    Check(ReachedAll, 'random selection can start with every photo including other dates');
    LastIsFallback := True;
    for Trial := 1 to 50 do
    begin
      Items := Index.AllCandidates(WorkDir + 'random-2.jpg');
      LastIsFallback := LastIsFallback and (Length(Items) = PhotoCount) and
        (Items[0] <> 2) and (Items[High(Items)] = 2);
    end;
    Check(LastIsFallback, 'all-photo selection keeps the previous image last for unavailable-file fallback');
    Items := Index.CandidatesForDistance(EncodeDate(2026, 11, 14), 0, '');
    Check((Length(Items) = 1) and (Items[0] = 0), 'date selection still uses only the matching day after all-photo shuffling');
  finally
    Index.Free;
    RandSeed := PreviousSeed;
  end;
end;

procedure TestSettings;
var Settings, Loaded: TAppSettings; FileName: string;
begin
  FileName := AppFile(SettingsName);
  { The runners place this executable in build/tests-*. Never overwrite a user's settings. }
  if FileExists(FileName) then
    raise Exception.Create('Run core tests in a directory without settings.json: ' + FileName);
  try
    Settings := LoadSettings;
    try
      Check(not Settings.RandomFromAll and not Settings.AutoEnabled and (Settings.Mode = cmDaily),
        'new installation defaults to date selection and disabled automation');
    finally Settings.Free; end;
    AtomicWriteText(FileName,
      '{"version":1,"mode":"three-hours","auto_enabled":true,"folders":["C:\\Photos"]}');
    Settings := LoadSettings;
    try
      Check(not Settings.RandomFromAll and Settings.AutoEnabled and
        (Settings.Mode = cmThreeHours) and (Settings.Folders[0] = 'C:\Photos'),
        'legacy settings without random_from_all retain the date-based mode');
      Settings.RandomFromAll := True;
      SaveSettings(Settings);
      Loaded := LoadSettings;
      try
        Check(Loaded.RandomFromAll and Loaded.AutoEnabled and
          (Loaded.Mode = cmThreeHours) and (Loaded.Folders[0] = 'C:\Photos'),
          'all-photo choice survives a restart without changing timing or folders');
      finally Loaded.Free; end;
      Settings.RandomFromAll := False;
      Loaded := LoadSettings;
      try Check(Loaded.RandomFromAll, 'unsaved UI settings do not affect the stored selection mode');
      finally Loaded.Free; end;
      Settings.Mode := cmDaily;
      SaveSettings(Settings);
      Loaded := LoadSettings;
      try Check(not Loaded.RandomFromAll and (Loaded.Mode = cmDaily),
        'saving the unchecked option restores date selection');
      finally Loaded.Free; end;
    finally Settings.Free; end;
  finally
    DeleteFile(FileName);
  end;
end;

procedure TestTiming;
var S: TAppState; T, UTC: TDateTime;
begin
  S := EmptyState;
  T := EncodeDate(2026, 10, 29) + EncodeTime(10, 0, 0, 0);
  UTC := T - 3 / 24;
  Check(ShouldChange(cmDaily, rrCheck, S, T, UTC), 'first automatic run changes');
  S.LastSuccessUTC := UTC;
  S.LastLocalDay := LocalDayText(T);
  Check(not ShouldChange(cmDaily, rrSession, S, T + 0.1, UTC + 0.1), 'daily mode skips second session');
  Check(ShouldChange(cmDaily, rrCheck, S, T + 1, UTC + 1), 'daily mode changes next calendar day');
  Check(ShouldChange(cmDaily, rrManual, S, T, UTC), 'manual change bypasses daily limit');
  Check(not ShouldChange(cmThreeHours, rrCheck, S, T + 2/24, UTC + 2/24), 'two hours is not due');
  Check(ShouldChange(cmThreeHours, rrCheck, S, T + 3/24, UTC + 3/24), 'three hours is due');
  Check(ShouldChange(cmThreeHours, rrSession, S, T + 1/24, UTC + 1/24), 'resume changes before three hours');
  Check(not ShouldChange(cmThreeHours, rrSession, S, T, UTC + 5/SecsPerDay),
    'a successful unlock check also suppresses duplicate resume');
  S.LastSessionUTC := UTC;
  Check(not ShouldChange(cmThreeHours, rrSession, S, T, UTC + 5/SecsPerDay), 'duplicate resume is suppressed');
  Check(not ShouldChange(cmThreeHours, rrCheck, S, T, UTC + 20/SecsPerDay), 'unlock after resume is a no-op');
  Check(ShouldChange(cmThreeHours, rrCheck, S, T, UTC - 1), 'clock moved backwards cannot block forever');
end;

procedure TestIndexer;
var Folders: TStringList; Worker: TIndexThread; P: TIndexProgress;
  Root, Child, OutputFile, Before: string; Loaded: TPhotoIndex;
  Items: TIntegerArray; I, PNGCount: Integer;
begin
  Root := WorkDir + 'photos'; Child := Root + PathDelim + 'sub';
  ForceDirectories(Child);
  MakeExif(Root + '/a.JPG', '2018:08:15 13:14:15', True, 1);
  MakeExif(Child + '/b.jpeg', '2020:02:29 00:00:00', False, 6);
  MakeExif(Child + '/c.jpg', '2020:02:29 00:00:00', True, 1, False, False);
  MakePNG(Child + '/d.PNG', '2018:08:15 13:14:15', True, 1);
  MakePNG(Child + '/e.png', '2020:02:29 00:00:00', False, 6, True, True);
  MakePNG(Child + '/no-date.png', '2018:08:15 13:14:15', True, 1, False);
  AtomicWriteText(Child + '/ignored.gif', 'not a supported format');
  OutputFile := WorkDir + 'scan.json';
  Folders := TStringList.Create;
  try
    Folders.Add(Root); Folders.Add(Child);
    Worker := TIndexThread.Create(Folders, OutputFile);
    try
      Worker.StartScanning; Worker.WaitFor; P := Worker.Progress;
      Check(P.Done and not P.Cancelled and (P.Processed = 6) and
        (P.Indexed = 6) and (P.WithoutDate = 2) and (P.Errors = 0), 'mixed JPEG/PNG recursive scan, overlapping roots and counters');
    finally Worker.Free; end;
    Loaded := LoadIndex(OutputFile);
    try
      Check((Loaded.Count = 6) and (Loaded.DatedCount = 4) and (Loaded.UndatedCount = 2),
        'one shared index contains both formats and a separate undated list');
      PNGCount := 0;
      for I := 0 to Loaded.Count - 1 do
        if SameText(ExtractFileExt(Loaded.PhotoAt(I).FileName), '.png') then Inc(PNGCount);
      Check(PNGCount = 3, 'all PNG paths including undated survive index save/load');
      Items := Loaded.CandidatesForDistance(EncodeDate(2026, 8, 15), 0, '');
      Check(Length(Items) = 2, 'date candidates mix JPEG and PNG');
      Items := Loaded.AllCandidates('');
      Check(Length(Items) = 6, 'random selection includes dated and undated images');
    finally Loaded.Free; end;
    Before := ReadTextFile(OutputFile);
    Worker := TIndexThread.Create(Folders, OutputFile);
    try
      Worker.Cancel; Worker.StartScanning; Worker.WaitFor;
      Check(Worker.Progress.Cancelled and (ReadTextFile(OutputFile) = Before), 'cancel preserves old index');
    finally Worker.Free; end;
    Folders.Add(WorkDir + 'missing-root');
    Worker := TIndexThread.Create(Folders, OutputFile);
    try
      Worker.StartScanning; Worker.WaitFor;
      Check(Worker.Progress.Cancelled and (ReadTextFile(OutputFile) = Before), 'unavailable root preserves old index');
    finally Worker.Free; end;
  finally Folders.Free; end;
  DeleteFile(OutputFile);
  DeleteFile(Root + '/a.JPG'); DeleteFile(Child + '/b.jpeg'); DeleteFile(Child + '/c.jpg');
  DeleteFile(Child + '/d.PNG'); DeleteFile(Child + '/e.png');
  DeleteFile(Child + '/no-date.png'); DeleteFile(Child + '/ignored.gif');
  RemoveDir(Child); RemoveDir(Root);
end;

procedure TestUndatedIndex;
var Index, Loaded: TPhotoIndex; P: TPhoto; Items: TIntegerArray;
  FileName, ValidJSON, LegacyJSON, Caption: string; I, Distance, N: Integer;
  DateOnly: Boolean;

  procedure RejectJSON(const Text, Name: string);
  var Bad: TPhotoIndex; Rejected: Boolean;
  begin
    AtomicWriteText(FileName, Text);
    Rejected := False;
    try Bad := LoadIndex(FileName); Bad.Free;
    except on E: EReadError do Rejected := True; end;
    Check(Rejected, Name);
  end;

begin
  FileName := WorkDir + 'undated-index.json';
  Index := TPhotoIndex.Create;
  try
    P.FileName := WorkDir + 'screen.png'; P.HasDate := False;
    P.TakenAt := EncodeDate(2025, 6, 8); P.Orientation := 6;
    Index.Add(P);
    Check((Index.Count = 1) and (Index.UndatedCount = 1) and (Index.DatedCount = 0),
      'undated photo has its own bucket');
    Check((not Index.PhotoAt(0).HasDate) and (Index.PhotoAt(0).TakenAt = 0),
      'unknown date is explicit and stale dates are cleared');
    Items := Index.AllCandidates(P.FileName);
    Check((Length(Items) = 1) and (Items[0] = 0), 'one undated photo can be selected again');
    P.FileName := WorkDir + 'dated.jpg'; P.HasDate := True;
    P.TakenAt := EncodeDate(2018, 8, 15); Index.Add(P);
    P.FileName := WorkDir + 'zero-date.jpg'; P.TakenAt := 0; Index.Add(P);
    Check((Index.DatedCount = 2) and (Index.UndatedCount = 1),
      'a real date at TDateTime zero is not confused with unknown date');
    Caption := PhotoCaption(Index.PhotoAt(0));
    Check(Pos(PhotoText('Без даты'), Caption) = 1, 'undated caption has no invented calendar date');
    Check(Pos('15.08.2018', PhotoCaption(Index.PhotoAt(1))) = 1, 'dated caption still includes capture date');
    Check(Pos('30.12.1899', PhotoCaption(Index.PhotoAt(2))) = 1, 'valid zero date retains its caption');
    N := 0; DateOnly := True;
    for Distance := 0 to CalendarDays div 2 do
    begin
      Items := Index.CandidatesForDistance(EncodeDate(2026, 8, 15), Distance, '');
      Inc(N, Length(Items));
      for I := 0 to High(Items) do DateOnly := DateOnly and Index.PhotoAt(Items[I]).HasDate;
    end;
    Check(DateOnly and (N = 2), 'calendar and nearest-day search exclude undated at every distance');
    Items := Index.AllCandidates(Index.PhotoAt(0).FileName);
    Check((Length(Items) = 3) and (Items[2] = 0), 'random pool combines both lists and avoids the last undated image');
    SaveIndex(FileName, Index);
    ValidJSON := ReadTextFile(FileName);
    Check((Pos('"version":2', ValidJSON) > 0) and (Pos('"undated":[', ValidJSON) > 0),
      'index version two persists a separate undated list');
    Loaded := LoadIndex(FileName);
    try
      Check((Loaded.Count = 3) and (Loaded.DatedCount = 2) and (Loaded.UndatedCount = 1),
        'dated and undated counts round trip');
      Items := Loaded.UndatedItems;
      P := Loaded.PhotoAt(Items[0]);
      Check((not P.HasDate) and (P.TakenAt = 0) and (P.Orientation = 6) and
        SameFileName(P.FileName, WorkDir + 'screen.png'), 'undated path and orientation round trip');
      Check(Pos('taken_at', Copy(ValidJSON, Pos('"undated":', ValidJSON), MaxInt)) = 0,
        'undated JSON has no fabricated taken_at');
    finally Loaded.Free; end;
    RejectJSON(StringReplace(ValidJSON, '"without_date":1', '"without_date":0', []),
      'inconsistent undated count rejected');
    RejectJSON(StringReplace(ValidJSON, 'screen.png', 'dated.jpg', [rfReplaceAll]),
      'duplicate path across dated and undated lists rejected');
    RejectJSON(StringReplace(ValidJSON, '"undated":[{',
      '"undated":[{"taken_at":"2020-01-01T00:00:00",', []), 'date in undated list rejected');
    RejectJSON(StringReplace(ValidJSON, '"undated":[', '"other":[', []),
      'version two requires the undated list');
  finally Index.Free; end;
  Index := TPhotoIndex.Create;
  try
    P.FileName := WorkDir + 'legacy.jpg'; P.HasDate := True;
    P.TakenAt := EncodeDate(2018, 8, 15); P.Orientation := 1;
    Index.Add(P); SaveIndex(FileName, Index);
    LegacyJSON := StringReplace(ReadTextFile(FileName), '"version":2', '"version":1', []);
    LegacyJSON := StringReplace(LegacyJSON, ',"undated":[]', '', []);
    LegacyJSON := StringReplace(LegacyJSON, '"without_date":0', '"without_date":75', []);
    AtomicWriteText(FileName, LegacyJSON);
    Loaded := LoadIndex(FileName);
    try
      Check((Loaded.Count = 1) and (Loaded.DatedCount = 1) and (Loaded.UndatedCount = 0),
        'legacy v1 skipped count does not invent undated entries');
      SaveIndex(FileName, Loaded);
      Check(Pos('"version":2', ReadTextFile(FileName)) > 0, 'legacy index upgrades on save');
    finally Loaded.Free; end;
  finally Index.Free; DeleteFile(FileName); end;
end;

procedure TestUndatedScreenshots;
const Count = 75;
var Root, FileName, OutputFile: string; Folders: TStringList; Worker: TIndexThread;
  Progress: TIndexProgress; Index: TPhotoIndex; Items: TIntegerArray;
  I, D, Candidates: Integer;
begin
  Root := WorkDir + 'screenshots'; ForceDirectories(Root);
  OutputFile := WorkDir + 'screenshots-index.json';
  for I := 1 to Count do
    MakePNG(Root + PathDelim + IntToStr(I) + '.png', '2018:08:15 13:14:15', True, 1, False);
  Folders := TStringList.Create;
  try
    Folders.Add(Root);
    Worker := TIndexThread.Create(Folders, OutputFile);
    try
      Worker.StartScanning; Worker.WaitFor; Progress := Worker.Progress;
      Check(Progress.Done and not Progress.Cancelled and (Progress.Processed = Count) and
        (Progress.Indexed = Count) and (Progress.WithoutDate = Count) and (Progress.Errors = 0),
        'all 75 screenshots without EXIF are indexed');
    finally Worker.Free; end;
    Index := LoadIndex(OutputFile);
    try
      Check((Index.Count = Count) and (Index.UndatedCount = Count) and (Index.DatedCount = 0),
        'screenshots-only index survives restart');
      Items := Index.AllCandidates('');
      Check(Length(Items) = Count, 'random selection works with no dated photos');
      Candidates := 0;
      for D := 0 to CalendarDays div 2 do
      begin
        Items := Index.CandidatesForDistance(Date, D, '');
        Inc(Candidates, Length(Items));
      end;
      Check(Candidates = 0, 'date mode never falls back to screenshots without dates');
    finally Index.Free; end;
  finally
    Folders.Free;
    DeleteFile(OutputFile);
    for I := 1 to Count do
    begin
      FileName := Root + PathDelim + IntToStr(I) + '.png'; DeleteFile(FileName);
    end;
    RemoveDir(Root);
  end;
end;

procedure TestScheduleXML;
var S: string;
begin
  S := SessionTaskXML('C:\A&B\PhotoWallpaper.exe', 'C:\A&B', 'S-1-5-21-123');
  Check((Pos('A&amp;B', S) > 0) and (Pos('Power-Troubleshooter', S) > 0) and
    (Pos('<WakeToRun>false', S) > 0), 'XML escapes paths, listens for resume, does not wake PC');
  S := CheckTaskXML('C:\App.exe', 'C:\', 'S-1-5-21-123', cmDaily, Now);
  Check((Pos('SessionUnlock', S) > 0) and (Pos('TimeTrigger', S) = 0), 'daily has unlock but no clock trigger');
  S := CheckTaskXML('C:\App.exe', 'C:\', 'S-1-5-21-123', cmThreeHours, EncodeDate(2026, 10, 29) + 0.5);
  Check((Pos('<Interval>PT3H</Interval>', S) > 0) and
    (Pos('2026-10-29T12:00:00', S) > 0), 'three-hour timer boundary and repetition');
  Check((Pos('--auto --reason=check', S) > 0) and
    (Pos('<ExecutionTimeLimit>PT10M</ExecutionTimeLimit>', S) > 0), 'wallpaper checks remain short-lived');

end;

procedure TestJSON;
var V: TJSONData; Obj, RoundTrip: TJSONObject; S: string; Sep: Char;
  procedure Reject(const Text, Name: string);
  var Bad: TJSONData;
  begin
    try
      Bad := GetJSON(Text);
      Bad.Free;
      Check(False, Name);
    except on E: EReadError do Check(True, Name); end;
  end;
begin
  V := GetJSON('{"name":"A\\B\"C\nD\u0045","number":-12.5e2,"yes":true,"items":["x"],"nothing":null}');
  try
    Obj := TJSONObject(V);
    Check(Obj.Get('name', '') = 'A\B"C'#10'DE', 'JSON escaped strings');
    Check(Abs(Obj.Get('number', 0.0) + 1250) < 0.001, 'JSON exponent number');
    Check(Obj.Get('yes', False) and (Obj.Arrays['items'].Strings[0] = 'x'), 'JSON boolean and array');
    Check(Obj.Get('missing', 7) = 7, 'JSON missing member default');
  finally V.Free; end;
  Sep := DecimalSeparator;
  Obj := TJSONObject.Create;
  try
    DecimalSeparator := ',';
    Obj.Add('time', 45594.25);
    Obj.Add('path', 'C:\Photos & App\a.jpg');
    S := Obj.FormatJSON;
    Check(Pos('45594.25', S) > 0, 'JSON decimal point independent of locale');
    RoundTrip := TJSONObject(GetJSON(S));
    try
      Check(Abs(RoundTrip.Get('time', 0.0) - 45594.25) < 0.00001, 'JSON floating-point timestamp round trip');
      Check(RoundTrip.Get('path', '') = 'C:\Photos & App\a.jpg', 'JSON Windows path round trip');
    finally RoundTrip.Free; end;
  finally
    DecimalSeparator := Sep;
    Obj.Free;
  end;
  V := GetJSON('{"text":"\uD83D\uDE00"}');
  try
    Check(Pos('\uD83D\uDE00', V.FormatJSON) > 0, 'JSON surrogate pair preserved');
  finally V.Free; end;
  V := GetJSON('{"text":"'#$F0#$9F#$98#$80'"}');
  try
    Check(Pos('\uD83D\uDE00', V.FormatJSON) > 0, 'JSON four-byte UTF-8 supported without modern RTL');
  finally V.Free; end;
  Reject('{"x":1,"x":2}', 'JSON duplicate member rejected');
  Reject('[1,]', 'JSON trailing array comma rejected');
  Reject('{"x":1,}', 'JSON trailing object comma rejected');
  Reject('01', 'JSON leading zero rejected');
  Reject('1.', 'JSON incomplete fraction rejected');
  Reject('1e+', 'JSON incomplete exponent rejected');
  Reject('true false', 'JSON trailing data rejected');
  Reject('"\q"', 'JSON invalid escape rejected');
  Reject('"\uD800"', 'JSON unpaired high surrogate rejected');
  Reject('"\uDC00"', 'JSON unpaired low surrogate rejected');
  Reject('"\uZZZZ"', 'JSON invalid hex rejected');
  Reject('"unterminated', 'JSON truncated string rejected');
  Reject('"'#1'"', 'JSON control character rejected');
  Reject('"'#$C0#$AF'"', 'JSON invalid UTF-8 rejected');
  Reject(StringOfChar('[', 70) + '0' + StringOfChar(']', 70), 'JSON nesting limit');
end;

procedure TestSharedText;
var W: WideString; S: string; Obj, Loaded: TJSONObject; Arr: TJSONData;
begin
  W := 'Фотографии';
  S := PhotoText(W);
  Check(PhotoText('Фотографии') = S, 'CP1251 source literals use application encoding');
  {$IFDEF FPC}
  Check(PhotoWide(S) = W, 'UTF-8 text round trip for LCL and Windows APIs');
  Check(PhotoUTF8(S) = UTF8Encode(W), 'UTF-8 log text is not encoded twice');
  {$ELSE}
  Check(S = string(W), 'VCL text uses the current Windows ANSI code page');
  Check(PhotoWide(S) = WideString(S), 'VCL text converts to UTF-16 for Windows APIs');
  {$ENDIF}
  Obj := TJSONObject.Create;
  try
    Obj.Add(S, S);
    Loaded := TJSONObject(GetJSON(Obj.FormatJSON));
    try
      Check(Loaded.Get(S, '') = S, 'non-ASCII JSON keys and values round trip');
      Arr := GetJSON('[' + JSONStringLiteral(S) + ']');
      try
        Check(TJSONArray(Arr).Strings[0] = S, 'streamed JSON preserves non-ASCII text');
      finally Arr.Free; end;
    finally Loaded.Free; end;
  finally Obj.Free; end;
  {$IFDEF FPC}
  Check(SizeOf(TPhotoUInt) = SizeOf(Pointer), 'GDI+ token has pointer size');
  {$ELSE}
  Check(SizeOf(TPhotoUInt) = 4, 'Delphi 7 GDI+ token is 32-bit');
  {$ENDIF}
end;

procedure TestCommandArguments;
begin
  Check(QuoteWindowsArg('') = '""', 'empty Windows argument');
  Check(QuoteWindowsArg('C:\My Photos\app.exe') = '"C:\My Photos\app.exe"', 'Windows path with spaces');
  Check(QuoteWindowsArg('C:\') = '"C:\\"', 'Windows trailing backslash');
  Check(QuoteWindowsArg('a"b') = '"a\"b"', 'Windows embedded quote');
  Check(QuoteWindowsArg('x\"y') = '"x\\\"y"', 'Windows backslash before quote');
end;

begin
  Randomize;
  WorkDir := IncludeTrailingPathDelimiter(PhotoTempDirectory) +
    'PhotoWallpaper-tests-' + IntToHex(Random(MaxInt), 8) + PathDelim;
  ForceDirectories(WorkDir);
  try
    TestExif;
    TestPNGExif;
    TestSelectionAndStorage;
    TestManualCandidates;
    TestAllCandidates;
    TestSettings;
    TestTiming;
    TestJSON;
    TestSharedText;
    TestCommandArguments;
    TestIndexer;
    TestUndatedIndex;
    TestUndatedScreenshots;
    TestScheduleXML;
    WriteLn('All ', Passed, ' checks passed.');
    RemoveDir(WorkDir);
  except
    on E: Exception do
    begin
      WriteLn(E.ClassName, ': ', E.Message);
      WriteLn('Test files: ', WorkDir);
      Halt(1);
    end;
  end;
end.
