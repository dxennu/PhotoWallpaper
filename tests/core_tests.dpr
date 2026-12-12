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

procedure TestManualCandidates;
var Index: TPhotoIndex; P: TPhoto; Items: TIntegerArray; Today: TDateTime;
begin
  Today := EncodeDate(2026, 11, 14);
  Index := TPhotoIndex.Create;
  try
    P.FileName := WorkDir + 'today.jpg';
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
begin
  Root := WorkDir + 'photos'; Child := Root + PathDelim + 'sub';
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
      Worker.StartScanning; Worker.WaitFor; P := Worker.Progress;
      Check(P.Done and not P.Cancelled and (P.Processed = 3) and
        (P.Indexed = 2) and (P.WithoutDate = 1), 'recursive scan, overlapping roots, JPEG filtering and counters');
    finally Worker.Free; end;
    Loaded := LoadIndex(OutputFile);
    try Check(Loaded.Count = 2, 'worker atomically published index'); finally Loaded.Free; end;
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
  Check((Pos('--auto --reason=check', S) > 0) and
    (Pos('<ExecutionTimeLimit>PT10M</ExecutionTimeLimit>', S) > 0), 'wallpaper checks remain short-lived');
  S := TrayTaskXML('C:\A&B\App.exe', 'C:\A&B', 'S-1-5-21-123');
  Check((Pos('<Arguments>--tray</Arguments>', S) > 0) and (Pos('--auto', S) = 0),
    'resident task only launches the tray');
  Check((Pos('<LogonTrigger>', S) > 0) and (Pos('TimeTrigger', S) = 0) and
    (Pos('EventTrigger', S) = 0), 'tray starts at logon without extra wallpaper triggers');
  Check(Pos('<ExecutionTimeLimit>PT0S</ExecutionTimeLimit>', S) > 0,
    'resident tray has no scheduler time limit');
  Check((Pos('<LogonType>InteractiveToken</LogonType>', S) > 0) and
    (Pos('<WakeToRun>false</WakeToRun>', S) > 0) and (Pos('A&amp;B', S) > 0),
    'tray runs as the logged-in user, escapes paths and never wakes the computer');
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
    TestSelectionAndStorage;
    TestManualCandidates;
    TestAllCandidates;
    TestSettings;
    TestTiming;
    TestJSON;
    TestSharedText;
    TestCommandArguments;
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
