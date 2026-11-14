unit PhotoCompat;

{$I photocompiler.inc}

interface

uses SysUtils;

type
  {$IFDEF FPC}TPhotoUInt = PtrUInt;{$ELSE}TPhotoUInt = Cardinal;{$ENDIF}

const
  {$IFDEF FPC}
  PhotoAppPrefix = 'PhotoWallpaper-';
  PhotoLogName = 'PhotoWallpaper.log';
  {$ELSE}
  PhotoAppPrefix = 'PhotoWallpaper-D7-';
  PhotoLogName = 'PhotoWallpaper_D7.log';
  {$ENDIF}

function PhotoText(const Value: WideString): string;
function PhotoWide(const Value: string): WideString;
function PhotoUTF8(const Value: string): string;

function PhotoLocalToUTC(Value: TDateTime): TDateTime;
function PhotoUTCToLocal(Value: TDateTime): TDateTime;
function PhotoTempDirectory: string;
function QuoteWindowsArg(const Value: string): string;

implementation

uses {$IFDEF WINDOWS}Windows{$ELSE}DateUtils{$ENDIF};

function PhotoText(const Value: WideString): string;
begin
  {$IFDEF FPC}Result := UTF8Encode(Value);{$ELSE}Result := string(Value);{$ENDIF}
end;

function PhotoWide(const Value: string): WideString;
begin
  {$IFDEF FPC}Result := UTF8Decode(Value);{$ELSE}Result := WideString(Value);{$ENDIF}
end;

function PhotoUTF8(const Value: string): string;
begin
  {$IFDEF FPC}Result := Value;{$ELSE}Result := UTF8Encode(WideString(Value));{$ENDIF}
end;


function QuoteWindowsArg(const Value: string): string;
var I, Slashes: Integer;
begin
  Result := '"';
  Slashes := 0;
  for I := 1 to Length(Value) do
    if Value[I] = '\' then Inc(Slashes)
    else
    begin
      if Value[I] = '"' then
        Result := Result + StringOfChar('\', Slashes * 2 + 1) + '"'
      else Result := Result + StringOfChar('\', Slashes) + Value[I];
      Slashes := 0;
    end;
  Result := Result + StringOfChar('\', Slashes * 2) + '"';
end;

{$IFDEF WINDOWS}
function WinLocalToUTC(Zone: Pointer; const Local: TSystemTime;
  var Universal: TSystemTime): BOOL; stdcall;
  external 'kernel32.dll' name 'TzSpecificLocalTimeToSystemTime';

function PhotoLocalToUTC(Value: TDateTime): TDateTime;
var Local, Universal: TSystemTime;
begin
  DateTimeToSystemTime(Value, Local);
  if not WinLocalToUTC(nil, Local, Universal) then RaiseLastOSError;
  Result := SystemTimeToDateTime(Universal);
end;

function PhotoUTCToLocal(Value: TDateTime): TDateTime;
var Local, Universal: TSystemTime;
begin
  DateTimeToSystemTime(Value, Universal);
  if not SystemTimeToTzSpecificLocalTime(nil, Universal, Local) then RaiseLastOSError;
  Result := SystemTimeToDateTime(Local);
end;

function PhotoTempDirectory: string;
var Buffer: array[0..MAX_PATH] of WideChar; N: DWORD;
begin
  N := GetTempPathW(Length(Buffer), @Buffer[0]);
  if (N = 0) or (N >= DWORD(Length(Buffer))) then RaiseLastOSError;
  Result := IncludeTrailingPathDelimiter(PhotoText(WideString(PWideChar(@Buffer[0]))));
end;
{$ELSE}
{ Only the portable tests use this branch, never the Delphi application. }
function PhotoLocalToUTC(Value: TDateTime): TDateTime;
begin Result := LocalTimeToUniversal(Value); end;
function PhotoUTCToLocal(Value: TDateTime): TDateTime;
begin Result := UniversalTimeToLocal(Value); end;
function PhotoTempDirectory: string;
begin Result := GetTempDir(False); end;
{$ENDIF}

{$IFDEF FPC}
initialization
  { Match the LCL UTF-8 RTL also in command-line tools and unit tests. }
  SetMultiByteConversionCodePage(65001);
  SetMultiByteRTLFileSystemCodePage(65001);
{$ENDIF}

end.
