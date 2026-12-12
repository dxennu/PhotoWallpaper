unit PhotoExif;

{$I photocompiler.inc}

interface

uses PhotoCompat, Classes, SysUtils, PhotoCore;

{ Reads JPEG APP1 / PNG eXIf metadata without decoding image pixels. }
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
  Result := (Offset >= 0) and (Count >= 0) and
    (Offset <= Int64(Length(FData))) and
    (Count <= Int64(Length(FData)) - Offset);
end;

function TExifReader.U16(Offset: Int64): Word;
begin
  if not Has(Offset, 2) then raise EReadError.Create('EXIF: offset outside metadata');
  if FLittle then Result := FData[Offset] or (Word(FData[Offset + 1]) shl 8)
  else Result := (Word(FData[Offset]) shl 8) or FData[Offset + 1];
end;

function TExifReader.U32(Offset: Int64): LongWord;
begin
  if not Has(Offset, 4) then raise EReadError.Create('EXIF: offset outside metadata');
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

function ReadJPEGExif(Stream: TStream; out TakenAt: TDateTime;
  out Orientation: Integer): Boolean;
var
  Reader: TExifReader;
  B, Marker, Hi, Lo: Byte;
  SegmentLength, DataLength: Integer;
  Data, Tiff: TPhotoBytes;
begin
  Result := False;
  TakenAt := 0;
  Orientation := 1;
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
  end;
end;

function BigEndian32(const Data: array of Byte; Offset: Integer): LongWord;
begin
  Result := (LongWord(Data[Offset]) shl 24) or
    (LongWord(Data[Offset + 1]) shl 16) or
    (LongWord(Data[Offset + 2]) shl 8) or Data[Offset + 3];
end;

function PNGCRCByte(CRC: LongWord; Value: Byte): LongWord;
var I: Integer;
begin
  Result := CRC xor Value;
  for I := 1 to 8 do
    if (Result and 1) <> 0 then Result := (Result shr 1) xor $EDB88320
    else Result := Result shr 1;
end;

function ReadPNGExif(Stream: TStream; out TakenAt: TDateTime;
  out Orientation: Integer): Boolean;
const
  Signature: array[0..7] of Byte = ($89, $50, $4E, $47, $0D, $0A, $1A, $0A);
  MaxExifBytes = 16 * 1024 * 1024;
var Header: array[0..7] of Byte; StoredCRC: array[0..3] of Byte;
  Data: TPhotoBytes; DataLength, CRC: LongWord; Name: string;
  I: Integer; First: Boolean; Reader: TExifReader;
begin
  Result := False;
  TakenAt := 0;
  Orientation := 1;
  if Stream.Read(Header, SizeOf(Header)) <> SizeOf(Header) then Exit;
  for I := 0 to 7 do if Header[I] <> Signature[I] then Exit;
  First := True;
  while Stream.Size - Stream.Position >= 12 do
  begin
    Stream.ReadBuffer(Header, SizeOf(Header));
    DataLength := BigEndian32(Header, 0);
    if (DataLength > $7FFFFFFF) or
      (Int64(DataLength) + 4 > Stream.Size - Stream.Position) then Exit;
    SetString(Name, PAnsiChar(@Header[4]), 4);
    if First and ((Name <> 'IHDR') or (DataLength <> 13)) then Exit;
    First := False;
    if Name = 'IEND' then Exit;
    if Name = 'eXIf' then
    begin
      { PNG stores TIFF directly, without JPEG's Exif/NULL prefix. Bound the
        allocation and verify this metadata chunk's CRC before trusting dates. }
      if (DataLength < 8) or (DataLength > MaxExifBytes) then Exit;
      SetLength(Data, Integer(DataLength));
      Stream.ReadBuffer(Data[0], Length(Data));
      Stream.ReadBuffer(StoredCRC, SizeOf(StoredCRC));
      CRC := $FFFFFFFF;
      for I := 4 to 7 do CRC := PNGCRCByte(CRC, Header[I]);
      for I := 0 to Length(Data) - 1 do CRC := PNGCRCByte(CRC, Data[I]);
      if (CRC xor $FFFFFFFF) <> BigEndian32(StoredCRC, 0) then Exit;
      Reader := TExifReader.Create;
      try Result := Reader.Parse(Data, TakenAt, Orientation);
      finally Reader.Free; end;
      Exit;
    end;
    { Skip compressed pixels and unrelated metadata, including PNG tIME.
      Continue past IDAT: existing PNG encoders may place eXIf after it. }
    Stream.Seek(Int64(DataLength) + 4, soCurrent);
  end;
end;

function ReadPhotoExif(const FileName: string; out TakenAt: TDateTime;
  out Orientation: Integer): Boolean;
var Stream: TFileStream; Header: array[0..1] of Byte;
begin
  Result := False;
  TakenAt := 0;
  Orientation := 1;
  Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    if Stream.Read(Header, SizeOf(Header)) <> SizeOf(Header) then Exit;
    Stream.Position := 0;
    if (Header[0] = $FF) and (Header[1] = $D8) then
      Result := ReadJPEGExif(Stream, TakenAt, Orientation)
    else if (Header[0] = $89) and (Header[1] = $50) then
      Result := ReadPNGExif(Stream, TakenAt, Orientation);
  finally Stream.Free; end;
end;

end.
