unit PhotoProcess;

{$I photocompiler.inc}

interface

uses SysUtils;

function RunConsoleProcess(const Exe: string; const Args: array of string;
  out Output: string): Integer;

implementation

uses Windows, PhotoCompat;

function PhotoGetTickCount64: Int64; stdcall;
  external 'kernel32.dll' name 'GetTickCount64';

function RunConsoleProcess(const Exe: string; const Args: array of string;
  out Output: string): Integer;
var
  SA: TSecurityAttributes;
  {$IFDEF FPC}
  SI: TStartupInfoW;
  {$ELSE}
  { Delphi 7 uses TStartupInfo for CreateProcessW too. Text fields stay nil. }
  SI: TStartupInfo;
  {$ENDIF}
  PI: TProcessInformation;
  ReadPipe, WritePipe, NullInput: THandle;
  Command: string;
  WideExe, WideCommand, WideOutput: WideString;
  Available, ReadCount, ExitCode, WaitCode: DWORD;
  Started: Int64;
  Buffer: array[0..4095] of AnsiChar;
  Part: string;
  I, N: Integer;
  Running: Boolean;

  procedure Drain;
  begin
    repeat
      if not PeekNamedPipe(ReadPipe, nil, 0, nil, @Available, nil) then
      begin
        if GetLastError = ERROR_BROKEN_PIPE then Exit;
        RaiseLastOSError;
      end;
      if Available = 0 then Exit;
      if Available > SizeOf(Buffer) then Available := SizeOf(Buffer);
      if not ReadFile(ReadPipe, Buffer, Available, ReadCount, nil) then RaiseLastOSError;
      if ReadCount = 0 then Exit;
      { Drain the whole pipe, but retain at most 256 KB of diagnostic text. }
      if Length(Output) < 262144 then
      begin
        SetString(Part, PAnsiChar(@Buffer[0]), ReadCount);
        Output := Output + Part;
      end;
    until False;
  end;

begin
  Output := '';
  ReadPipe := 0; WritePipe := 0; NullInput := INVALID_HANDLE_VALUE;
  FillChar(PI, SizeOf(PI), 0);
  Running := False;
  FillChar(SA, SizeOf(SA), 0);
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  try
    if not CreatePipe(ReadPipe, WritePipe, @SA, 0) then RaiseLastOSError;
    if not SetHandleInformation(ReadPipe, HANDLE_FLAG_INHERIT, 0) then RaiseLastOSError;
    NullInput := CreateFile('NUL', GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE,
      @SA, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
    if NullInput = INVALID_HANDLE_VALUE then RaiseLastOSError;
    FillChar(SI, SizeOf(SI), 0);
    SI.cb := SizeOf(SI);
    SI.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
    SI.wShowWindow := SW_HIDE;
    SI.hStdInput := NullInput;
    SI.hStdOutput := WritePipe;
    SI.hStdError := WritePipe;
    Command := QuoteWindowsArg(Exe);
    for I := Low(Args) to High(Args) do Command := Command + ' ' + QuoteWindowsArg(Args[I]);
    WideExe := PhotoWide(Exe);
    WideCommand := PhotoWide(Command);
    if not CreateProcessW(PWideChar(WideExe), PWideChar(WideCommand), nil, nil,
      True, $08000000 {CREATE_NO_WINDOW}, nil, nil, SI, PI) then RaiseLastOSError;
    Running := True;
    CloseHandle(WritePipe); WritePipe := 0;
    CloseHandle(NullInput); NullInput := INVALID_HANDLE_VALUE;
    CloseHandle(PI.hThread); PI.hThread := 0;
    Started := PhotoGetTickCount64;
    repeat
      Drain;
      WaitCode := WaitForSingleObject(PI.hProcess, 20);
      if WaitCode = WAIT_FAILED then RaiseLastOSError;
      if WaitCode = WAIT_OBJECT_0 then Break;
      if PhotoGetTickCount64 - Started > 30000 then
        raise Exception.Create('Task Scheduler did not respond within 30 seconds');
    until False;
    Running := False;
    Drain;
    if not GetExitCodeProcess(PI.hProcess, ExitCode) then RaiseLastOSError;
    Result := Integer(ExitCode);
    if Output <> '' then
    begin
      N := MultiByteToWideChar(CP_OEMCP, 0, PChar(Output), Length(Output), nil, 0);
      if N > 0 then
      begin
        SetLength(WideOutput, N);
        MultiByteToWideChar(CP_OEMCP, 0, PChar(Output), Length(Output), PWideChar(WideOutput), N);
        Output := PhotoText(WideOutput);
      end;
    end;
  finally
    if Running then
    begin
      TerminateProcess(PI.hProcess, 1);
      WaitForSingleObject(PI.hProcess, 3000);
    end;
    if PI.hThread <> 0 then CloseHandle(PI.hThread);
    if PI.hProcess <> 0 then CloseHandle(PI.hProcess);
    if NullInput <> INVALID_HANDLE_VALUE then CloseHandle(NullInput);
    if WritePipe <> 0 then CloseHandle(WritePipe);
    if ReadPipe <> 0 then CloseHandle(ReadPipe);
  end;
end;

end.
