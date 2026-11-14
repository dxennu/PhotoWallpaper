unit PhotoExif;

{$I photocompiler.inc}

interface

uses PhotoCompat, Classes, SysUtils, PhotoCore;

{ Reads only JPEG headers. No external EXIF program or image decoding required. }
function ReadPhotoExif(const FileName: string; out TakenAt: TDateTime;
  out Orientation: Integer): Boolean;

implementation

type
  TExifReader = class
  private
    FData: TPhotoBytes;
    FLittle: Boolean;
    function Has(Offset, Count: Int64): Boolean;
    function U16(Offset: Int64): Word;
    function U32(Offset: Int64): LongWord;
    function FindTag(IFD: LongWord; Tag: Word; out Entry: Int64): Boolean;
  public
    function Parse(const Data: TPhotoBytes; out TakenAt: TDateTime;
      out Orientation: Integer): Boolean;
  end;

function TExifReader.Has(Offset, Count: Int64): Boolean;
begin
  Result := (Offset <= Int64(Length(FData))) and
    (Count <= Int64(Length(FData)) - Offset);
end;

function TExifReader.U16(Offset: Int64): Word;
begin
  if not Has(Offset, 2) then raise EReadError.Create('EXIF: offset outside APP1');
  if FLittle then Result := FData[Offset] or (Word(FData[Offset + 1]) shl 8)
  else Result := (Word(FData[Offset]) shl 8) or FData[Offset + 1];
end;

function TExifReader.U32(Offset: Int64): LongWord;
begin
  if not Has(Offset, 4) then raise EReadError.Create('EXIF: offset outside APP1');
  if FLittle then Result := LongWord(U16(Offset)) or (LongWord(U16(Offset + 2)) shl 16)
  else Result := (LongWord(U16(Offset)) shl 16) or U16(Offset + 2);
end;

function TExifReader.FindTag(IFD: LongWord; Tag: Word; out Entry: Int64): Boolean;
var N, I: Integer; Start: Int64;
begin
  Result := False;
  if not Has(IFD, 2) then Exit;
  N := U16(IFD);
  Start := Int64(IFD) + 2;
  if not Has(Start, Int64(N) * 12) then Exit;
  for I := 0 to N - 1 do
  begin
    Entry := Start + Int64(I) * 12;
    if U16(Entry) = Tag then begin Result := True; Exit; end;
  end;
end;

function TExifReader.Parse(const Data: TPhotoBytes; out TakenAt: TDateTime;
  out Orientation: Integer): Boolean;
var IFD0, ExifIFD, Count, Offset: LongWord; Entry: Int64; S: string; I: Integer;
begin
  Result := False;
  TakenAt := 0;
  Orientation := 1;
  FData := Data;
  if not Has(0, 8) then Exit;
  if (FData[0] = Ord('I')) and (FData[1] = Ord('I')) then FLittle := True
  else if (FData[0] = Ord('M')) and (FData[1] = Ord('M')) then FLittle := False
  else Exit;
  if U16(2) <> 42 then Exit;
  IFD0 := U32(4);
  if FindTag(IFD0, $0112, Entry) and (U16(Entry + 2) = 3) and
    (U32(Entry + 4) = 1) then
  begin
    I := U16(Entry + 8);
    if (I >= 1) and (I <= 8) then Orientation := I;
  end;
  if not FindTag(IFD0, $8769, Entry) then Exit;
  if (U16(Entry + 2) <> 4) or (U32(Entry + 4) <> 1) then Exit;
  ExifIFD := U32(Entry + 8);
  if not FindTag(ExifIFD, $9003, Entry) then Exit;
  if U16(Entry + 2) <> 2 then Exit;
  Count := U32(Entry + 4);
  Offset := U32(Entry + 8);
  if (Count < 19) or not Has(Offset, Count) then Exit;
  SetLength(S, 19);
  for I := 1 to 19 do S[I] := Chr(FData[Int64(Offset) + I - 1]);
  Result := ParseCaptureDate(S, TakenAt);
end;

function ReadPhotoExif(const FileName: string; out TakenAt: TDateTime;
  out Orientation: Integer): Boolean;
var
  Stream: TFileStream;
  Reader: TExifReader;
  B, Marker, Hi, Lo: Byte;
  SegmentLength, DataLength: Integer;
  Data, Tiff: TPhotoBytes;
begin
  Result := False;
  TakenAt := 0;
  Orientation := 1;
  Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  Reader := TExifReader.Create;
  try
    if (Stream.Read(Hi, 1) <> 1) or (Stream.Read(Lo, 1) <> 1) then Exit;
    if (Hi <> $FF) or (Lo <> $D8) then Exit;
    while Stream.Position < Stream.Size do
    begin
      if Stream.Read(B, 1) <> 1 then Exit;
      if B <> $FF then Exit;
      repeat
        if Stream.Read(Marker, 1) <> 1 then Exit;
      until Marker <> $FF;
      if (Marker = $DA) or (Marker = $D9) then Exit;
      if (Marker = $01) or ((Marker >= $D0) and (Marker <= $D7)) then Continue;
      if (Stream.Read(Hi, 1) <> 1) or (Stream.Read(Lo, 1) <> 1) then Exit;
      SegmentLength := (Integer(Hi) shl 8) or Lo;
      if SegmentLength < 2 then Exit;
      DataLength := SegmentLength - 2;
      if Stream.Position + DataLength > Stream.Size then Exit;
      if Marker = $E1 then
      begin
        SetLength(Data, DataLength);
        if DataLength > 0 then Stream.ReadBuffer(Data[0], DataLength);
        if (DataLength >= 14) and (Data[0] = Ord('E')) and
          (Data[1] = Ord('x')) and (Data[2] = Ord('i')) and
          (Data[3] = Ord('f')) and (Data[4] = 0) and (Data[5] = 0) then
        begin
          Tiff := Copy(Data, 6, DataLength - 6);
          if Reader.Parse(Tiff, TakenAt, Orientation) then begin Result := True; Exit; end;
        end;
      end
      else Stream.Seek(DataLength, soCurrent);
    end;
  finally
    Reader.Free;
    Stream.Free;
  end;
end;

end.
