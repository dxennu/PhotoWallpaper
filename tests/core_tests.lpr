program CoreTests;

{$mode objfpc}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Classes, SysUtils, DateUtils, PhotoCore, PhotoExif, PhotoStorage,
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
var B: TBytes; S: TFileStream; I: Integer;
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
  Check(not ReadPhotoExif(FileName, D, O), 'non JPEG rejected');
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

procedure TestTiming;
var S: TAppState; T, UTC: TDateTime;
begin
  S := Default(TAppState);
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
begin
  Root := WorkDir + 'photos'; Child := Root + DirectorySeparator + 'sub';
  ForceDirectories(Child);
  MakeExif(Root + '/a.JPG', '2018:08:15 13:14:15', True, 1);
  MakeExif(Child + '/b.jpeg', '2020:02:29 00:00:00', False, 6);
  MakeExif(Child + '/c.jpg', '2020:02:29 00:00:00', True, 1, False, False);
  AtomicWriteText(Child + '/ignored.png', 'not a JPEG');
  OutputFile := WorkDir + 'scan.json';
  Folders := TStringList.Create;
  try
    Folders.Add(Root); Folders.Add(Child);
    Worker := TIndexThread.Create(Folders, OutputFile);
    try
      Worker.Start; Worker.WaitFor; P := Worker.Progress;
      Check(P.Done and not P.Cancelled and (P.Processed = 3) and
        (P.Indexed = 2) and (P.WithoutDate = 1), 'recursive scan, overlapping roots, JPEG filtering and counters');
    finally Worker.Free; end;
    Loaded := LoadIndex(OutputFile);
    try Check(Loaded.Count = 2, 'worker atomically published index'); finally Loaded.Free; end;
    Before := ReadTextFile(OutputFile);
    Worker := TIndexThread.Create(Folders, OutputFile);
    try
      Worker.Cancel; Worker.Start; Worker.WaitFor;
      Check(Worker.Progress.Cancelled and (ReadTextFile(OutputFile) = Before), 'cancel preserves old index');
    finally Worker.Free; end;
    Folders.Add(WorkDir + 'missing-root');
    Worker := TIndexThread.Create(Folders, OutputFile);
    try
      Worker.Start; Worker.WaitFor;
      Check(Worker.Progress.Cancelled and (ReadTextFile(OutputFile) = Before), 'unavailable root preserves old index');
    finally Worker.Free; end;
  finally Folders.Free; end;
  DeleteFile(OutputFile);
  DeleteFile(Root + '/a.JPG'); DeleteFile(Child + '/b.jpeg'); DeleteFile(Child + '/c.jpg');
  DeleteFile(Child + '/ignored.png'); RemoveDir(Child); RemoveDir(Root);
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
end;

begin
  Randomize;
  WorkDir := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    'PhotoWallpaper-tests-' + IntToHex(Random(MaxInt), 8) + DirectorySeparator;
  ForceDirectories(WorkDir);
  try
    TestExif;
    TestSelectionAndStorage;
    TestTiming;
    TestIndexer;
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
