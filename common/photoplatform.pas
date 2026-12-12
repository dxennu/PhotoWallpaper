unit PhotoPlatform;

{$I photocompiler.inc}

interface

uses PhotoCompat, Classes, SysUtils, Windows;

type
  TAppMutex = class
  private
    FHandle: THandle;
    FAcquired: Boolean;
  public
    constructor Create(const Purpose: string; WaitMS: DWORD = 0;
      AcrossInstallations: Boolean = False);
    destructor Destroy; override;
    property Acquired: Boolean read FAcquired;
  end;

function UserSID: string;
function InstallationID: string;
function SystemExe(const Name: string): string;
procedure LogMessage(const Text: string);
procedure EnableDPIAwareness;

implementation

uses PhotoCore, PhotoStorage;

function ConvertSidToStringSidW(Sid: Pointer; out Text: PWideChar): BOOL; stdcall;
  external 'advapi32.dll' name 'ConvertSidToStringSidW';

function UserSID: string;
type TTokenUserData = record Sid: Pointer; Attributes: DWORD; end;
var Token: THandle; Needed: DWORD; Buffer: Pointer; Text: PWideChar;
begin
  if not OpenProcessToken(GetCurrentProcess, TOKEN_QUERY, Token) then RaiseLastOSError;
  try
    Needed := 0;
    GetTokenInformation(Token, TokenUser, nil, 0, Needed);
    if Needed = 0 then RaiseLastOSError;
    GetMem(Buffer, Needed);
    try
      if not GetTokenInformation(Token, TokenUser, Buffer, Needed, Needed) then RaiseLastOSError;
      if not ConvertSidToStringSidW(TTokenUserData(Buffer^).Sid, Text) then RaiseLastOSError;
      try Result := PhotoText(WideString(Text)); finally LocalFree(HLOCAL(Text)); end;
    finally FreeMem(Buffer); end;
  finally CloseHandle(Token); end;
end;


function InstallationID: string;
var S: string; H: LongWord; I: Integer;
begin
  S := NormalizedPath(ParamStr(0)) + '|' + UserSID;
  H := 2166136261;
  for I := 1 to Length(S) do H := LongWord((Int64(H xor Ord(S[I])) * 16777619) and $FFFFFFFF);
  Result := IntToHex(H, 8);
end;


constructor TAppMutex.Create(const Purpose: string; WaitMS: DWORD;
  AcrossInstallations: Boolean);
var Name: WideString; Code: DWORD;
begin
  inherited Create;
  if AcrossInstallations then
    Name := PhotoWide('Local\PhotoWallpaper-' + UserSID + '-' + Purpose)
  else Name := PhotoWide('Local\' + PhotoAppPrefix + InstallationID + '-' + Purpose);
  FHandle := CreateMutexW(nil, False, PWideChar(Name));
  if FHandle = 0 then RaiseLastOSError;
  Code := WaitForSingleObject(FHandle, WaitMS);
  FAcquired := (Code = WAIT_OBJECT_0) or (Code = WAIT_ABANDONED);
  if Code = WAIT_FAILED then RaiseLastOSError;
end;

destructor TAppMutex.Destroy;
begin
  if FAcquired then ReleaseMutex(FHandle);
  if FHandle <> 0 then CloseHandle(FHandle);
  inherited Destroy;
end;

function SystemExe(const Name: string): string;
var Buffer: array[0..32767] of WideChar; N: UINT;
begin
  N := GetSystemDirectoryW(@Buffer[0], Length(Buffer));
  if (N = 0) or (N >= Length(Buffer)) then RaiseLastOSError;
  Result := IncludeTrailingPathDelimiter(PhotoText(WideString(PWideChar(@Buffer[0])))) + Name;
end;

procedure LogMessage(const Text: string);
var Lock: TAppMutex; Stream: TFileStream; Line, FileName: string;
begin
  { Logging must never mask the actual operation's result. }
  try
    Lock := TAppMutex.Create('log', 1000);
    try
      if not Lock.Acquired then Exit;
      FileName := AppFile(PhotoLogName);
      if FileExists(FileName) then
      begin
        Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
        try
          if Stream.Size > 2 * 1024 * 1024 then
          begin
            FreeAndNil(Stream);
            ReplaceFileAtomically(FileName, FileName + '.old');
          end;
        finally Stream.Free; end;
      end;
      if FileExists(FileName) then Stream := TFileStream.Create(FileName, fmOpenWrite or fmShareDenyWrite)
      else Stream := TFileStream.Create(FileName, fmCreate);
      try
        Stream.Seek(0, soEnd);
        Line := FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + '  ' + Text + sLineBreak;
        Line := PhotoUTF8(Line);
        Stream.WriteBuffer(Line[1], Length(Line));
      finally Stream.Free; end;
    finally Lock.Free; end;
  except
    { A read-only directory may prevent a diagnostic from being saved. }
  end;
end;

procedure EnableDPIAwareness;
type TSetDPIAware = function: BOOL; stdcall;
var Module: HMODULE; Proc: TSetDPIAware;
begin
  Module := GetModuleHandle('user32.dll');
  Proc := TSetDPIAware(GetProcAddress(Module, 'SetProcessDPIAware'));
  if Assigned(Proc) then Proc();
end;

end.
