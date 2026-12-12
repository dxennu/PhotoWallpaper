unit PhotoTray;

{$I photocompiler.inc}
{$IFDEF FPC}{$PACKRECORDS C}{$ENDIF}

interface

uses Windows, {$IFNDEF FPC}Messages,{$ENDIF} Classes, SysUtils, PhotoCompat;

type
  TPhotoTray = class
  private
    FWindow: HWND;
    FTaskbarCreated: UINT;
    FAvailable, FChangeEnabled: Boolean;
    FOnShow, FOnChange, FOnExit: TNotifyEvent;
    function NotifyIcon(Operation: DWORD): Boolean;
    procedure AddIcon;
    procedure PopupMenu;
    function WindowMessage(Msg: UINT; WParam: WPARAM; LParam: LPARAM): LRESULT;
  public
    constructor Create(OnShow, OnChange, OnExit: TNotifyEvent);
    destructor Destroy; override;
    property Available: Boolean read FAvailable;
    property ChangeEnabled: Boolean read FChangeEnabled write FChangeEnabled;
  end;

function ActivatePhotoWindow: Boolean;

implementation

uses PhotoPlatform;

type
  { Explicit Windows 7+ layout, independent of the old Delphi ShellAPI headers. }
  TPhotoNotifyIconData = record
    Size: DWORD;
    Window: HWND;
    ID, Flags, CallbackMessage: UINT;
    Icon: HICON;
    Tip: array[0..127] of WideChar;
    State, StateMask: DWORD;
    Info: array[0..255] of WideChar;
    Version: UINT;
    InfoTitle: array[0..63] of WideChar;
    InfoFlags: DWORD;
    GUID: TGUID;
    BalloonIcon: HICON;
  end;
  TPhotoWindowClass = record
    Style: UINT;
    WindowProc: Pointer;
    ClassExtra, WindowExtra: Integer;
    Instance: HINST;
    Icon: HICON;
    Cursor: HCURSOR;
    Background: HBRUSH;
    MenuName, ClassName: PWideChar;
  end;

const
  TrayCallback = WM_APP + 71;
  TrayShow = WM_APP + 72;
  TrayCommand = WM_APP + 73;
  CommandOpen = 1;
  CommandChange = 2;
  CommandExit = 3;
  IconID = 1;

function NativeNotifyIcon(Operation: DWORD; var Data: TPhotoNotifyIconData): BOOL;
  stdcall; external 'shell32.dll' name 'Shell_NotifyIconW';
function NativeRegisterClass(const Data: TPhotoWindowClass): ATOM;
  stdcall; external 'user32.dll' name 'RegisterClassW';
function NativeAllowForeground(ProcessID: DWORD): BOOL;
  stdcall; external 'user32.dll' name 'AllowSetForegroundWindow';
function NativeTrackPopupMenu(Menu: HMENU; Flags: UINT; X, Y, Reserved: Integer;
  Window: HWND; Rect: Pointer): UINT;
  stdcall; external 'user32.dll' name 'TrackPopupMenu';

function WindowName: WideString;
begin
  Result := PhotoWide(PhotoAppPrefix + InstallationID + '-tray-window');
end;

function ActivatePhotoWindow: Boolean;
var Window: HWND; Name: WideString; ProcessID: DWORD;
begin
  Name := WindowName;
  Window := FindWindowW(nil, PWideChar(Name));
  Result := Window <> 0;
  if not Result then Exit;
  GetWindowThreadProcessId(Window, @ProcessID);
  NativeAllowForeground(ProcessID);
  Result := PostMessage(Window, TrayShow, 0, 0);
end;

function TrayWindowProc(Window: HWND; Msg: UINT; WParam: WPARAM;
  LParam: LPARAM): LRESULT; stdcall;
var Tray: TPhotoTray;
begin
  {$IFDEF CPU64}
  Tray := TPhotoTray(Pointer(GetWindowLongPtrW(Window, GWLP_USERDATA)));
  {$ELSE}
  Tray := TPhotoTray(Pointer(GetWindowLongW(Window, GWL_USERDATA)));
  {$ENDIF}
  if Tray = nil then
  begin
    Result := DefWindowProcW(Window, Msg, WParam, LParam);
    Exit;
  end;
  try
    Result := Tray.WindowMessage(Msg, WParam, LParam);
  except
    on E: Exception do
    begin
      LogMessage(PhotoText('Трей: ') + E.Message);
      Result := 0;
    end;
  end;
end;

constructor TPhotoTray.Create(OnShow, OnChange, OnExit: TNotifyEvent);
var WC: TPhotoWindowClass; ClassName, Name: WideString;
begin
  inherited Create;
  FOnShow := OnShow;
  FOnChange := OnChange;
  FOnExit := OnExit;
  FChangeEnabled := True;
  FTaskbarCreated := RegisterWindowMessageW('TaskbarCreated');
  ClassName := 'PhotoWallpaper.TrayWindow';
  FillChar(WC, SizeOf(WC), 0);
  WC.WindowProc := @TrayWindowProc;
  WC.Instance := HInstance;
  WC.ClassName := PWideChar(ClassName);
  if (NativeRegisterClass(WC) = 0) and
    (GetLastError <> ERROR_CLASS_ALREADY_EXISTS) then RaiseLastOSError;
  Name := WindowName;
  { A hidden top-level window receives TaskbarCreated broadcasts. }
  FWindow := CreateWindowExW(0, PWideChar(ClassName), PWideChar(Name),
    0, 0, 0, 0, 0, 0, 0, HInstance, nil);
  if FWindow = 0 then RaiseLastOSError;
  {$IFDEF CPU64}
  SetWindowLongPtrW(FWindow, GWLP_USERDATA, LONG_PTR(Self));
  {$ELSE}
  SetWindowLongW(FWindow, GWL_USERDATA, Longint(Self));
  {$ENDIF}
  AddIcon;
  { Retry if Explorer is still starting or is being restarted. }
  SetTimer(FWindow, 1, 5000, nil);
end;

destructor TPhotoTray.Destroy;
begin
  if FWindow <> 0 then
  begin
    KillTimer(FWindow, 1);
    NotifyIcon(2 {NIM_DELETE});
    {$IFDEF CPU64}
    SetWindowLongPtrW(FWindow, GWLP_USERDATA, 0);
    {$ELSE}
    SetWindowLongW(FWindow, GWL_USERDATA, 0);
    {$ENDIF}
    DestroyWindow(FWindow);
  end;
  inherited Destroy;
end;

function TPhotoTray.NotifyIcon(Operation: DWORD): Boolean;
var Data: TPhotoNotifyIconData; Tip: WideString;
begin
  FillChar(Data, SizeOf(Data), 0);
  Data.Size := SizeOf(Data);
  Data.Window := FWindow;
  Data.ID := IconID;
  if Operation = 0 {NIM_ADD} then
  begin
    Data.Flags := 1 or 2 or 4 or $80; {NIF_MESSAGE, NIF_ICON, NIF_TIP, NIF_SHOWTIP}
    Data.CallbackMessage := TrayCallback;
    Data.Icon := LoadIconW(HInstance, 'MAINICON');
    if Data.Icon = 0 then Data.Icon := LoadIconW(0, PWideChar(32512 {IDI_APPLICATION}));
    Tip := 'PhotoWallpaper';
    Move(Tip[1], Data.Tip[0], Length(Tip) * SizeOf(WideChar));
  end;
  if Operation = 4 {NIM_SETVERSION} then Data.Version := 4;
  Result := NativeNotifyIcon(Operation, Data);
end;

procedure TPhotoTray.AddIcon;
begin
  FAvailable := NotifyIcon(0 {NIM_ADD});
  if FAvailable then NotifyIcon(4 {NIM_SETVERSION});
end;

procedure TPhotoTray.PopupMenu;
var Menu: HMENU; P: TPoint; Command, Flags: UINT; Text: WideString;
begin
  Menu := CreatePopupMenu;
  if Menu = 0 then RaiseLastOSError;
  try
    Text := PhotoWide(PhotoText('Открыть PhotoWallpaper'));
    AppendMenuW(Menu, MF_STRING, CommandOpen, PWideChar(Text));
    Text := PhotoWide(PhotoText('Сменить обои сейчас'));
    Flags := MF_STRING;
    if not FChangeEnabled then Flags := Flags or MF_GRAYED;
    AppendMenuW(Menu, Flags, CommandChange, PWideChar(Text));
    AppendMenuW(Menu, MF_SEPARATOR, 0, nil);
    Text := PhotoWide(PhotoText('Убрать из планировщика и выйти'));
    AppendMenuW(Menu, MF_STRING, CommandExit, PWideChar(Text));
    GetCursorPos(P);
    SetForegroundWindow(FWindow);
    Command := NativeTrackPopupMenu(Menu, TPM_RETURNCMD or TPM_NONOTIFY or TPM_RIGHTBUTTON,
      P.X, P.Y, 0, FWindow, nil);
    PostMessage(FWindow, WM_NULL, 0, 0);
    { Invoke only after the native menu loop has finished. }
    if Command <> 0 then PostMessage(FWindow, TrayCommand, Command, 0);
  finally DestroyMenu(Menu); end;
end;

function TPhotoTray.WindowMessage(Msg: UINT; WParam: WPARAM; LParam: LPARAM): LRESULT;
var Event: Word;
begin
  Result := 0;
  if (FTaskbarCreated <> 0) and (Msg = FTaskbarCreated) then
  begin
    FAvailable := False;
    AddIcon;
    Exit;
  end;
  case Msg of
    WM_TIMER: if not FAvailable then AddIcon;
    WM_QUERYENDSESSION: Result := 1;
    TrayShow: if Assigned(FOnShow) then FOnShow(Self);
    TrayCommand:
      case WParam of
        CommandOpen: if Assigned(FOnShow) then FOnShow(Self);
        CommandChange: if FChangeEnabled and Assigned(FOnChange) then FOnChange(Self);
        CommandExit: if Assigned(FOnExit) then FOnExit(Self);
      end;
    TrayCallback:
      begin
        Event := LoWord(LParam);
        case Event of
          WM_CONTEXTMENU, WM_RBUTTONUP: PopupMenu;
          WM_LBUTTONDBLCLK, WM_USER {NIN_SELECT}, WM_USER + 1 {NIN_KEYSELECT}:
            PostMessage(FWindow, TrayShow, 0, 0);
        end;
      end;
  else Result := DefWindowProcW(FWindow, Msg, WParam, LParam);
  end;
end;

end.
