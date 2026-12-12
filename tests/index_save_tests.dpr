program IndexSaveTests;

{$APPTYPE CONSOLE}
{$I ..\common\photocompiler.inc}

uses Classes, SysUtils, DateUtils, PhotoCore, PhotoStorage, PhotoCompat;

type
  TSaveObserver = class
  public
    Calls, LastSaved, CancelAt: Integer;
    procedure Progress(Saved, Total: Integer; var Cancel: Boolean);
  end;

const PhotoCount = 250000;

var Passed: Integer;

procedure Check(Value: Boolean; const Name: string);
begin
  if not Value then raise Exception.Create('FAIL: ' + Name);
  Inc(Passed);
  WriteLn('PASS: ', Name);
end;

procedure TSaveObserver.Progress(Saved, Total: Integer; var Cancel: Boolean);
begin
  if (Saved < LastSaved) or (Saved > Total) then
    raise Exception.Create('Invalid save progress');
  LastSaved := Saved;
  Inc(Calls);
  Cancel := (CancelAt >= 0) and (Saved >= CancelAt);
end;

procedure Run;
var Index, Loaded: TPhotoIndex; P: TPhoto; Watch: TSaveObserver;
  Root, FileName: string; I, N: Integer; Started, Elapsed: TDateTime;
  Cancelled: Boolean; Stream: TFileStream; ByteCount: Int64;
begin
  Root := PhotoTempDirectory + 'PhotoWallpaper-save-test-' + IntToHex(Random(MaxInt), 8);
  ForceDirectories(Root);
  FileName := IncludeTrailingPathDelimiter(Root) + 'index.json';
  Index := TPhotoIndex.Create;
  Watch := TSaveObserver.Create;
  try
    for I := 0 to PhotoCount - 1 do
    begin
      P.FileName := 'C:\Photos\Set' + IntToStr(I mod 123) + '\image-' + IntToStr(I) + '.jpg';
      P.TakenAt := CalendarDate(I mod CalendarDays + 1) + EncodeTime(11, 22, 33, 0);
      P.HasDate := I mod 5 <> 0;
      if not P.HasDate then P.TakenAt := 0;
      P.Orientation := I mod 8 + 1;
      Index.Add(P);
    end;
    Index.FoundCount := Index.Count;
    Index.IndexedAt := CaptureDateText(Now);

    AtomicWriteText(FileName, 'previous index');
    Watch.CancelAt := 1024;
    Cancelled := False;
    try SaveIndex(FileName, Index, Watch.Progress);
    except on E: EAbort do Cancelled := True; end;
    Check(Cancelled and (Watch.LastSaved = 1024), 'cancellation during saving is observed');
    Check(ReadTextFile(FileName) = 'previous index', 'cancelled saving preserves the previous file');
    Check(not FileExists(FileName + '.tmp'), 'cancelled saving removes its temporary file');

    Watch.Calls := 0; Watch.LastSaved := 0;
    Watch.CancelAt := Index.DatedCount + 128 - Index.DatedCount mod 128;
    Cancelled := False;
    try SaveIndex(FileName, Index, Watch.Progress);
    except on E: EAbort do Cancelled := True; end;
    Check(Cancelled and (Watch.LastSaved > Index.DatedCount), 'cancellation works while streaming undated entries');
    Check(ReadTextFile(FileName) = 'previous index', 'undated cancellation preserves the previous file');
    Check(not FileExists(FileName + '.tmp'), 'undated cancellation removes its temporary file');

    Watch.Calls := 0; Watch.LastSaved := 0; Watch.CancelAt := -1;
    Started := Now;
    SaveIndex(FileName, Index, Watch.Progress);
    Elapsed := (Now - Started) * SecsPerDay;
    WriteLn('Save ', PhotoCount, ' entries: ', Elapsed:0:3, ' seconds (this machine/compiler only)');
    Check((Watch.Calls > 100) and (Watch.LastSaved = PhotoCount), 'saving reports incremental progress and completion');
    Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try ByteCount := Stream.Size; finally Stream.Free; end;
    Check(ByteCount > 65536 * 10, 'large index crosses many output buffer boundaries');
    WriteLn('Index size: ', ByteCount, ' bytes');

    Loaded := LoadIndex(FileName);
    try
      Check((Loaded.Count = Index.Count) and (Loaded.FoundCount = PhotoCount), 'all entries load from streamed JSON');
      N := 0;
      for I := 1 to CalendarDays do
      begin
        if Loaded.DayCount(I) <> Index.DayCount(I) then
          raise Exception.Create('Calendar bucket mismatch');
        Inc(N, Loaded.DayCount(I));
      end;
      Check((N = Index.DatedCount) and (Loaded.UndatedCount = PhotoCount div 5) and
        (N + Loaded.UndatedCount = PhotoCount), 'calendar buckets and large undated list round trip');
      for I := 0 to Loaded.Count - 1 do
      begin
        P := Loaded.PhotoAt(I);
        N := StrToInt(Copy(P.FileName, Pos('image-', P.FileName) + 6,
          Length(P.FileName) - Pos('image-', P.FileName) - 9));
        if (P.FileName <> Index.PhotoAt(N).FileName) or
          (P.TakenAt <> Index.PhotoAt(N).TakenAt) or
          (P.HasDate <> Index.PhotoAt(N).HasDate) or
          (P.Orientation <> Index.PhotoAt(N).Orientation) then
          raise Exception.Create('Photo metadata mismatch');
      end;
      Check(True, 'all photo paths, full dates and orientations round trip');
    finally Loaded.Free; end;
    Check(not FileExists(FileName + '.tmp'), 'successful saving removes its temporary file');
  finally
    Watch.Free;
    Index.Free;
    DeleteFile(FileName + '.tmp');
    DeleteFile(FileName);
    RemoveDir(Root);
  end;
end;

begin
  Randomize;
  try
    Run;
    WriteLn('All ', Passed, ' save checks passed.');
  except
    on E: Exception do
    begin
      WriteLn(E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;
end.
