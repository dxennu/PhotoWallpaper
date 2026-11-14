unit PhotoJSON;

{$I photocompiler.inc}

interface

uses PhotoCompat, Classes, SysUtils, Contnrs;

type
  TJSONType = (jtNull, jtString, jtNumber, jtBoolean, jtArray, jtObject);
  TJSONObject = class;
  TJSONArray = class;

  { A small owned JSON tree. Strings on disk are UTF-8, application strings follow PhotoCompat.
    No external components, DLLs, COM servers or Delphi generics are needed. }
  TJSONData = class
  private
    FKind: TJSONType;
    FText: WideString;
    FChildren: TObjectList;
    FNames: TStringList;
    procedure WriteJSON(Stream: TStringStream);
    function StringValue: string;
  public
    constructor Create(Kind: TJSONType; const Text: WideString);
    destructor Destroy; override;
    function FormatJSON: string;
    property JSONType: TJSONType read FKind;
  end;

  TJSONArray = class(TJSONData)
  private
    function GetCount: Integer;
    function GetObject(Index: Integer): TJSONObject;
    function GetString(Index: Integer): string;
  public
    constructor Create;
    procedure Add(Value: TJSONData); overload;
    procedure Add(const Value: string); overload;
    property Count: Integer read GetCount;
    property Objects[Index: Integer]: TJSONObject read GetObject;
    property Strings[Index: Integer]: string read GetString;
  end;

  TJSONObject = class(TJSONData)
  private
    function Find(const Name: string): TJSONData;
    function GetArray(const Name: string): TJSONArray;
  public
    constructor Create;
    procedure Add(const Name: string; Value: TJSONData); overload;
    procedure Add(const Name, Value: string); overload;
    procedure Add(const Name: string; Value: Integer); overload;
    procedure Add(const Name: string; Value: Double); overload;
    procedure Add(const Name: string; Value: Boolean); overload;
    function Get(const Name, DefaultValue: string): string; overload;
    function Get(const Name: string; DefaultValue: Integer): Integer; overload;
    function Get(const Name: string; DefaultValue: Double): Double; overload;
    function Get(const Name: string; DefaultValue: Boolean): Boolean; overload;
    property Arrays[const Name: string]: TJSONArray read GetArray;
  end;

function GetJSON(const Text: string): TJSONData;
function JSONStringLiteral(const Value: string): string;

implementation

procedure BadType;
begin
  raise EReadError.Create('JSON: unexpected value type');
end;

constructor TJSONData.Create(Kind: TJSONType; const Text: WideString);
begin
  inherited Create;
  FKind := Kind;
  FText := Text;
  if Kind in [jtArray, jtObject] then
  begin
    FChildren := TObjectList.Create(True);
    FNames := TStringList.Create;
    FNames.CaseSensitive := True;
  end;
end;

destructor TJSONData.Destroy;
begin
  FNames.Free;
  FChildren.Free;
  inherited Destroy;
end;

function TJSONData.StringValue: string;
begin
  if FKind <> jtString then BadType;
  Result := PhotoText(FText);
  if PhotoWide(Result) <> FText then
    raise EReadError.Create('JSON: text cannot be represented in the Windows ANSI code page');
end;

function QuoteJSON(const Value: WideString): string;
const HexDigits = '0123456789ABCDEF';
var I, P, N: Integer;
begin
  { Reserve once: at most six ASCII bytes per UTF-16 code unit. Avoid repeatedly
    reallocating a string for each character with Delphi 7's memory manager. }
  if Length(Value) > (MaxInt - 2) div 6 then raise EWriteError.Create('JSON string too large');
  SetLength(Result, Length(Value) * 6 + 2);
  Result[1] := '"';
  P := 2;
  for I := 1 to Length(Value) do
  begin
    N := Ord(Value[I]);
    case N of
      34, 92:
        begin
          Result[P] := '\'; Result[P + 1] := Char(N);
          Inc(P, 2);
        end;
      0..31, 127..65535:
        begin
          Result[P] := '\'; Result[P + 1] := 'u';
          Result[P + 2] := HexDigits[(N shr 12) + 1];
          Result[P + 3] := HexDigits[((N shr 8) and 15) + 1];
          Result[P + 4] := HexDigits[((N shr 4) and 15) + 1];
          Result[P + 5] := HexDigits[(N and 15) + 1];
          Inc(P, 6);
        end;
    else Result[P] := Char(N); Inc(P);
    end;
  end;
  Result[P] := '"';
  SetLength(Result, P);
end;

function JSONStringLiteral(const Value: string): string;
begin
  Result := QuoteJSON(PhotoWide(Value));
end;

{ Delphi 7's UTF-8 helpers predate complete surrogate-pair support. Decode
  explicitly, rejecting overlong sequences, invalid continuations and surrogates. }
function DecodeUTF8(const Raw: string): WideString;
var I, J, K, Remaining, B: Integer; Code, Minimum: Cardinal;
begin
  SetLength(Result, Length(Raw));
  I := 1; J := 0;
  while I <= Length(Raw) do
  begin
    B := Ord(Raw[I]); Inc(I);
    if B < $80 then begin Code := B; Remaining := 0; Minimum := 0; end
    else if (B >= $C2) and (B <= $DF) then
      begin Code := B and $1F; Remaining := 1; Minimum := $80; end
    else if (B >= $E0) and (B <= $EF) then
      begin Code := B and $0F; Remaining := 2; Minimum := $800; end
    else if (B >= $F0) and (B <= $F4) then
      begin Code := B and 7; Remaining := 3; Minimum := $10000; end
    else raise EReadError.Create('JSON: invalid UTF-8');
    if I + Remaining - 1 > Length(Raw) then raise EReadError.Create('JSON: truncated UTF-8');
    for K := 1 to Remaining do
    begin
      B := Ord(Raw[I]); Inc(I);
      if (B and $C0) <> $80 then raise EReadError.Create('JSON: invalid UTF-8 continuation');
      Code := (Code shl 6) or (B and $3F);
    end;
    if (Code < Minimum) or (Code > $10FFFF) or
      ((Code >= $D800) and (Code <= $DFFF)) then raise EReadError.Create('JSON: invalid UTF-8 code point');
    if Code <= $FFFF then begin Inc(J); Result[J] := WideChar(Code); end
    else
    begin
      Dec(Code, $10000);
      Inc(J); Result[J] := WideChar($D800 or (Code shr 10));
      Inc(J); Result[J] := WideChar($DC00 or (Code and $3FF));
    end;
  end;
  SetLength(Result, J);
end;

procedure TJSONData.WriteJSON(Stream: TStringStream);
var I: Integer;
begin
  case FKind of
    jtString: Stream.WriteString(QuoteJSON(FText));
    jtNumber, jtBoolean: Stream.WriteString(string(FText));
    jtNull: Stream.WriteString('null');
    jtArray, jtObject:
      begin
        if FKind = jtArray then Stream.WriteString('[') else Stream.WriteString('{');
        for I := 0 to FChildren.Count - 1 do
        begin
          if I > 0 then Stream.WriteString(',');
          if FKind = jtObject then
            Stream.WriteString(QuoteJSON(PhotoWide(FNames[I])) + ':');
          TJSONData(FChildren[I]).WriteJSON(Stream);
        end;
        if FKind = jtArray then Stream.WriteString(']') else Stream.WriteString('}');
      end;
  end;
end;

function TJSONData.FormatJSON: string;
var Stream: TStringStream;
begin
  Stream := TStringStream.Create('');
  try
    WriteJSON(Stream);
    Result := Stream.DataString + #13#10;
  finally Stream.Free; end;
end;

constructor TJSONArray.Create;
begin inherited Create(jtArray, ''); end;

procedure TJSONArray.Add(Value: TJSONData);
begin
  if Value = nil then raise EReadError.Create('JSON: nil array value');
  FChildren.Add(Value);
end;

procedure TJSONArray.Add(const Value: string);
begin Add(TJSONData.Create(jtString, PhotoWide(Value))); end;

function TJSONArray.GetCount: Integer;
begin Result := FChildren.Count; end;

function TJSONArray.GetObject(Index: Integer): TJSONObject;
begin
  if not (FChildren[Index] is TJSONObject) then BadType;
  Result := TJSONObject(FChildren[Index]);
end;

function TJSONArray.GetString(Index: Integer): string;
begin Result := TJSONData(FChildren[Index]).StringValue; end;

constructor TJSONObject.Create;
begin inherited Create(jtObject, ''); end;

procedure TJSONObject.Add(const Name: string; Value: TJSONData);
begin
  if Value = nil then raise EReadError.Create('JSON: nil object value');
  if FNames.IndexOf(Name) >= 0 then
  begin
    Value.Free;
    raise EReadError.Create('JSON: duplicate object member: ' + Name);
  end;
  FNames.Add(Name);
  FChildren.Add(Value);
end;

procedure TJSONObject.Add(const Name, Value: string);
begin Add(Name, TJSONData.Create(jtString, PhotoWide(Value))); end;
procedure TJSONObject.Add(const Name: string; Value: Integer);
begin Add(Name, TJSONData.Create(jtNumber, PhotoWide(IntToStr(Value)))); end;
procedure TJSONObject.Add(const Name: string; Value: Double);
var S: string;
begin
  S := StringReplace(FloatToStr(Value), DecimalSeparator, '.', []);
  Add(Name, TJSONData.Create(jtNumber, PhotoWide(S)));
end;
procedure TJSONObject.Add(const Name: string; Value: Boolean);
begin
  if Value then Add(Name, TJSONData.Create(jtBoolean, 'true'))
  else Add(Name, TJSONData.Create(jtBoolean, 'false'));
end;

function TJSONObject.Find(const Name: string): TJSONData;
var I: Integer;
begin
  I := FNames.IndexOf(Name);
  if I < 0 then Result := nil else Result := TJSONData(FChildren[I]);
end;

function TJSONObject.GetArray(const Name: string): TJSONArray;
var Value: TJSONData;
begin
  Value := Find(Name);
  if not (Value is TJSONArray) then BadType;
  Result := TJSONArray(Value);
end;

function TJSONObject.Get(const Name, DefaultValue: string): string;
var V: TJSONData;
begin
  V := Find(Name);
  if V = nil then Result := DefaultValue else Result := V.StringValue;
end;

function TJSONObject.Get(const Name: string; DefaultValue: Integer): Integer;
var V: TJSONData; Code: Integer;
begin
  V := Find(Name);
  Result := DefaultValue;
  if V = nil then Exit;
  if V.FKind <> jtNumber then BadType;
  Val(string(V.FText), Result, Code);
  if Code <> 0 then BadType;
end;

function TJSONObject.Get(const Name: string; DefaultValue: Double): Double;
var V: TJSONData; Code: Integer;
begin
  V := Find(Name);
  Result := DefaultValue;
  if V = nil then Exit;
  if V.FKind <> jtNumber then BadType;
  Val(string(V.FText), Result, Code);
  if Code <> 0 then BadType;
end;

function TJSONObject.Get(const Name: string; DefaultValue: Boolean): Boolean;
var V: TJSONData;
begin
  V := Find(Name);
  Result := DefaultValue;
  if V = nil then Exit;
  if V.FKind <> jtBoolean then BadType;
  Result := V.FText = 'true';
end;

type
  TJSONReader = class
  private
    FText: string;
    FPosition: Integer;
    function Peek: Char;
    procedure WhiteSpace;
    procedure Expect(C: Char);
    function ReadString: WideString;
    function ReadHex: Word;
    function ReadValue(Depth: Integer): TJSONData;
  public
    function Parse(const Text: string): TJSONData;
  end;

function TJSONReader.Peek: Char;
begin
  Result := #0;
  if FPosition <= Length(FText) then Result := FText[FPosition];
end;

procedure TJSONReader.WhiteSpace;
begin
  while Peek in [#9, #10, #13, ' '] do Inc(FPosition);
end;

procedure TJSONReader.Expect(C: Char);
begin
  if Peek <> C then
    raise EReadError.CreateFmt('JSON: expected %s at byte %d', [C, FPosition]);
  Inc(FPosition);
end;

function TJSONReader.ReadHex: Word;
var I, N: Integer; C: Char;
begin
  Result := 0;
  for I := 1 to 4 do
  begin
    C := Peek;
    case C of
      '0'..'9': N := Ord(C) - Ord('0');
      'a'..'f': N := Ord(C) - Ord('a') + 10;
      'A'..'F': N := Ord(C) - Ord('A') + 10;
    else raise EReadError.Create('JSON: invalid Unicode escape');
    end;
    Result := Result * 16 + N;
    Inc(FPosition);
  end;
end;

function TJSONReader.ReadString: WideString;
var Raw: string; C: Char; W, Low: Word;
  procedure Flush;
  begin
    if Raw = '' then Exit;
    Result := Result + DecodeUTF8(Raw);
    Raw := '';
  end;
begin
  Result := '';
  Raw := '';
  Expect('"');
  while Peek <> '"' do
  begin
    C := Peek;
    if Ord(C) < 32 then raise EReadError.Create('JSON: unterminated string or control character');
    Inc(FPosition);
    if C <> '\' then Raw := Raw + C
    else
    begin
      Flush;
      C := Peek;
      Inc(FPosition);
      case C of
        '"', '\', '/': Result := Result + WideChar(C);
        'b': Result := Result + #8;
        'f': Result := Result + #12;
        'n': Result := Result + #10;
        'r': Result := Result + #13;
        't': Result := Result + #9;
        'u':
          begin
            W := ReadHex;
            if (W >= $D800) and (W <= $DBFF) then
            begin
              Expect('\'); Expect('u');
              Low := ReadHex;
              if (Low < $DC00) or (Low > $DFFF) then
                raise EReadError.Create('JSON: invalid surrogate pair');
              Result := Result + WideChar(W) + WideChar(Low);
            end
            else if (W >= $DC00) and (W <= $DFFF) then
              raise EReadError.Create('JSON: unpaired surrogate')
            else Result := Result + WideChar(W);
          end;
      else raise EReadError.Create('JSON: invalid escape');
      end;
    end;
  end;
  Flush;
  Expect('"');
end;

function TJSONReader.ReadValue(Depth: Integer): TJSONData;
var Obj: TJSONObject; Arr: TJSONArray; Name: WideString;
  Start: Integer; Token: string;
  procedure Digits;
  begin
    if not (Peek in ['0'..'9']) then raise EReadError.Create('JSON: expected number');
    while Peek in ['0'..'9'] do Inc(FPosition);
  end;
begin
  if Depth > 64 then raise EReadError.Create('JSON: nesting limit exceeded');
  WhiteSpace;
  case Peek of
    '{':
      begin
        Inc(FPosition);
        Obj := TJSONObject.Create;
        try
          WhiteSpace;
          if Peek <> '}' then
            repeat
              WhiteSpace;
              Name := ReadString;
              if PhotoWide(PhotoText(Name)) <> Name then BadType;
              WhiteSpace; Expect(':');
              Obj.Add(PhotoText(Name), ReadValue(Depth + 1));
              WhiteSpace;
              if Peek <> ',' then Break;
              Inc(FPosition);
            until False;
          Expect('}');
          Result := Obj;
        except Obj.Free; raise; end;
      end;
    '[':
      begin
        Inc(FPosition);
        Arr := TJSONArray.Create;
        try
          WhiteSpace;
          if Peek <> ']' then
            repeat
              Arr.Add(ReadValue(Depth + 1));
              WhiteSpace;
              if Peek <> ',' then Break;
              Inc(FPosition);
            until False;
          Expect(']');
          Result := Arr;
        except Arr.Free; raise; end;
      end;
    '"': Result := TJSONData.Create(jtString, ReadString);
    't', 'f', 'n':
      begin
        case Peek of
          't': Token := 'true';
          'f': Token := 'false';
        else Token := 'null';
        end;
        if Copy(FText, FPosition, Length(Token)) <> Token then
          raise EReadError.Create('JSON: invalid literal');
        Inc(FPosition, Length(Token));
        if Token = 'null' then Result := TJSONData.Create(jtNull, '')
        else Result := TJSONData.Create(jtBoolean, WideString(Token));
      end;
    '-', '0'..'9':
      begin
        Start := FPosition;
        if Peek = '-' then Inc(FPosition);
        if Peek = '0' then Inc(FPosition) else Digits;
        if Peek = '.' then begin Inc(FPosition); Digits; end;
        if Peek in ['e', 'E'] then
        begin
          Inc(FPosition);
          if Peek in ['+', '-'] then Inc(FPosition);
          Digits;
        end;
        Result := TJSONData.Create(jtNumber, WideString(Copy(FText, Start, FPosition - Start)));
      end;
  else raise EReadError.CreateFmt('JSON: invalid value at byte %d', [FPosition]);
  end;
end;

function TJSONReader.Parse(const Text: string): TJSONData;
begin
  FText := Text;
  FPosition := 1;
  if Copy(Text, 1, 3) = #$EF#$BB#$BF then FPosition := 4;
  Result := ReadValue(0);
  try
    WhiteSpace;
    if FPosition <= Length(FText) then raise EReadError.Create('JSON: trailing data');
  except Result.Free; raise; end;
end;

function GetJSON(const Text: string): TJSONData;
var Reader: TJSONReader;
begin
  Reader := TJSONReader.Create;
  try Result := Reader.Parse(Text); finally Reader.Free; end;
end;

end.
