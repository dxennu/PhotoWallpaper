unit PhotoRender;

{$mode objfpc}{$H+}{$codepage utf8}{$packrecords c}

interface

uses SysUtils, PhotoCore;

procedure RenderWallpaper(const Photo: TPhoto; const TargetFile: string);
procedure SetDesktopWallpaper(const FileName: string);
function PhotoCaption(const Photo: TPhoto): string;

implementation

uses Windows, ActiveX, Math, PhotoStorage;

type
  TStartupInput = record
    Version: LongWord;
    DebugCallback: Pointer;
    SuppressBackgroundThread, SuppressExternalCodecs: LongBool;
  end;
  TRectF = record X, Y, Width, Height: Single; end;
  TEncoderParameter = record
    Guid: TGUID;
    NumberOfValues, ValueType: LongWord;
    Value: Pointer;
  end;
  TEncoderParameters = record
    Count: LongWord;
    Parameter: TEncoderParameter;
  end;
  { The prefix of the Windows IDesktopWallpaper vtable, in SDK order. }
  IPhotoDesktopWallpaper = interface(IUnknown)
    ['{B92B56A9-8B55-4E14-9A89-0199BBB6F93B}']
    function SetWallpaper(MonitorID, Wallpaper: PWideChar): HRESULT; stdcall;
    function GetWallpaper(MonitorID: PWideChar; out Wallpaper: PWideChar): HRESULT; stdcall;
    function GetMonitorDevicePathAt(Index: UINT; out MonitorID: PWideChar): HRESULT; stdcall;
    function GetMonitorDevicePathCount(out Count: UINT): HRESULT; stdcall;
    function GetMonitorRECT(MonitorID: PWideChar; out DisplayRect: TRect): HRESULT; stdcall;
    function SetBackgroundColor(Color: COLORREF): HRESULT; stdcall;
    function GetBackgroundColor(out Color: COLORREF): HRESULT; stdcall;
    function SetPosition(Position: Integer): HRESULT; stdcall;
  end;

const
  DesktopWallpaperCLSID: TGUID = '{C2CF3110-460E-4FC1-B9D0-8A1C0C9CC4BD}';
  DesktopWallpaperIID: TGUID = '{B92B56A9-8B55-4E14-9A89-0199BBB6F93B}';
  JpegEncoder: TGUID = '{557CF401-1A04-11D3-9A73-0000F81EF32E}';
  EncoderQuality: TGUID = '{1D5BE4B5-FA4A-452D-9CDD-5DB35105E7EB}';
  Rotation: array[1..8] of Integer = (0, 4, 2, 6, 5, 1, 7, 3);

function GdiplusStartup(out Token: PtrUInt; Input, Output: Pointer): Integer; stdcall; external 'gdiplus.dll';
procedure GdiplusShutdown(Token: PtrUInt); stdcall; external 'gdiplus.dll';
function GdipLoadImageFromFile(FileName: PWideChar; out Image: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipGetImageWidth(Image: Pointer; out Width: UINT): Integer; stdcall; external 'gdiplus.dll';
function GdipGetImageHeight(Image: Pointer; out Height: UINT): Integer; stdcall; external 'gdiplus.dll';
function GdipImageRotateFlip(Image: Pointer; RotationType: Integer): Integer; stdcall; external 'gdiplus.dll';
function GdipCreateBitmapFromScan0(Width, Height, Stride, PixelFormat: Integer;
  Scan0: Pointer; out Bitmap: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipGetImageGraphicsContext(Image: Pointer; out Graphics: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipSetInterpolationMode(Graphics: Pointer; Mode: Integer): Integer; stdcall; external 'gdiplus.dll';
function GdipSetPixelOffsetMode(Graphics: Pointer; Mode: Integer): Integer; stdcall; external 'gdiplus.dll';
function GdipGraphicsClear(Graphics: Pointer; Color: LongWord): Integer; stdcall; external 'gdiplus.dll';
function GdipDrawImageRectRect(Graphics, Image: Pointer; DX, DY, DW, DH, SX, SY, SW, SH: Single;
  SrcUnit: Integer; Attributes, Callback, CallbackData: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipCreateFontFamilyFromName(Name: PWideChar; Collection: Pointer;
  out Family: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipCreateFont(Family: Pointer; Size: Single; Style, UnitType: Integer;
  out Font: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipCreateSolidFill(Color: LongWord; out Brush: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipSetTextRenderingHint(Graphics: Pointer; Hint: Integer): Integer; stdcall; external 'gdiplus.dll';
function GdipCreateStringFormat(Flags, Language: Integer; out Format: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipSetStringFormatTrimming(Format: Pointer; Trimming: Integer): Integer; stdcall; external 'gdiplus.dll';
function GdipDrawString(Graphics: Pointer; Text: PWideChar; Length: Integer; Font: Pointer;
  Layout: Pointer; Format, Brush: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipSaveImageToFile(Image: Pointer; FileName: PWideChar; Encoder, Params: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipDisposeImage(Image: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipDeleteGraphics(Graphics: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipDeleteFontFamily(Family: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipDeleteFont(Font: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipDeleteBrush(Brush: Pointer): Integer; stdcall; external 'gdiplus.dll';
function GdipDeleteStringFormat(Format: Pointer): Integer; stdcall; external 'gdiplus.dll';

procedure Check(Status: Integer; const Action: string);
begin
  if Status <> 0 then raise Exception.CreateFmt(UTF8String('%s: ошибка GDI+ %d'), [Action, Status]);
end;

function PhotoCaption(const Photo: TPhoto): string;
begin
  Result := FormatDateTime('dd.mm.yyyy', Photo.TakenAt) + UTF8String(' · ') +
    ExtractFileName(ExcludeTrailingPathDelimiter(ExtractFilePath(Photo.FileName)));
end;

procedure RenderWallpaper(const Photo: TPhoto; const TargetFile: string);
var
  Input: TStartupInput; Token: PtrUInt;
  Source, Bitmap, Graphics, Family, Font, Brush, TextFormat: Pointer;
  W, H: Integer; SW, SH: UINT;
  SourceWidth, SourceHeight, X, Y, FontSize, Margin: Single;
  Layout: TRectF; Text, WideFile: UnicodeString;
  Params: TEncoderParameters; Quality: LongWord; Temp: string;
begin
  W := GetSystemMetrics(SM_CXSCREEN);
  H := GetSystemMetrics(SM_CYSCREEN);
  if (W <= 0) or (H <= 0) then raise Exception.Create(UTF8String('Не удалось определить размер монитора'));
  Input := Default(TStartupInput);
  Input.Version := 1;
  Check(GdiplusStartup(Token, @Input, nil), UTF8String('Инициализация обработки изображения'));
  Source := nil; Bitmap := nil; Graphics := nil; Family := nil;
  Font := nil; Brush := nil; TextFormat := nil;
  Temp := TargetFile + '.new';
  try
    WideFile := UTF8Decode(Photo.FileName);
    Check(GdipLoadImageFromFile(PWideChar(WideFile), Source), UTF8String('Открытие JPEG'));
    Check(GdipGetImageWidth(Source, SW), UTF8String('Ширина JPEG'));
    Check(GdipGetImageHeight(Source, SH), UTF8String('Высота JPEG'));
    if (SW = 0) or (SH = 0) or (QWord(SW) * SH > 150000000) then
      raise Exception.Create(UTF8String('Недопустимый размер JPEG (максимум 150 мегапикселей)'));
    Check(GdipImageRotateFlip(Source, Rotation[Photo.Orientation]), UTF8String('Поворот по EXIF'));
    Check(GdipGetImageWidth(Source, SW), UTF8String('Ширина после поворота'));
    Check(GdipGetImageHeight(Source, SH), UTF8String('Высота после поворота'));
    SourceWidth := SW;
    SourceHeight := SH;
    if SourceWidth / SourceHeight > W / H then SourceWidth := SourceHeight * W / H
    else SourceHeight := SourceWidth * H / W;
    X := (SW - SourceWidth) / 2;
    Y := (SH - SourceHeight) / 2;
    Check(GdipCreateBitmapFromScan0(W, H, 0, $26200A, nil, Bitmap), UTF8String('Создание копии'));
    Check(GdipGetImageGraphicsContext(Bitmap, Graphics), UTF8String('Создание холста'));
    Check(GdipGraphicsClear(Graphics, $FF000000), UTF8String('Подготовка холста'));
    Check(GdipSetInterpolationMode(Graphics, 7), UTF8String('Качество масштабирования'));
    Check(GdipSetPixelOffsetMode(Graphics, 2), UTF8String('Выравнивание пикселей'));
    Check(GdipDrawImageRectRect(Graphics, Source, 0, 0, W, H,
      X, Y, SourceWidth, SourceHeight, 2, nil, nil, nil), UTF8String('Масштабирование JPEG'));
    Check(GdipCreateFontFamilyFromName(PWideChar(UnicodeString('Segoe UI')), nil, Family), UTF8String('Шрифт'));
    FontSize := Max(18, H / 54);
    Margin := Max(12, H / 54);
    Check(GdipCreateFont(Family, FontSize, 0, 2, Font), UTF8String('Создание шрифта'));
    Check(GdipCreateSolidFill($FF000000, Brush), UTF8String('Цвет текста'));
    Check(GdipCreateStringFormat($1000, 0, TextFormat), UTF8String('Формат строки'));
    Check(GdipSetStringFormatTrimming(TextFormat, 3), UTF8String('Ограничение длины подписи'));
    Check(GdipSetTextRenderingHint(Graphics, 4), UTF8String('Сглаживание текста'));
    Layout.X := Margin; Layout.Y := Margin;
    Layout.Width := W - 2 * Margin; Layout.Height := 2 * FontSize;
    Text := UTF8Decode(PhotoCaption(Photo));
    Check(GdipDrawString(Graphics, PWideChar(Text), Length(Text), Font,
      @Layout, TextFormat, Brush), UTF8String('Нанесение подписи'));
    { No background rectangle is drawn: only black glyphs are composited. }
    GdipDeleteGraphics(Graphics); Graphics := nil;
    Quality := 94;
    Params := Default(TEncoderParameters);
    Params.Count := 1;
    Params.Parameter.Guid := EncoderQuality;
    Params.Parameter.NumberOfValues := 1;
    Params.Parameter.ValueType := 4;
    Params.Parameter.Value := @Quality;
    WideFile := UTF8Decode(Temp);
    Check(GdipSaveImageToFile(Bitmap, PWideChar(WideFile), @JpegEncoder, @Params), UTF8String('Сохранение копии'));
    ReplaceFileAtomically(Temp, TargetFile);
  finally
    if TextFormat <> nil then GdipDeleteStringFormat(TextFormat);
    if Brush <> nil then GdipDeleteBrush(Brush);
    if Font <> nil then GdipDeleteFont(Font);
    if Family <> nil then GdipDeleteFontFamily(Family);
    if Graphics <> nil then GdipDeleteGraphics(Graphics);
    if Bitmap <> nil then GdipDisposeImage(Bitmap);
    if Source <> nil then GdipDisposeImage(Source);
    GdiplusShutdown(Token);
    if FileExists(Temp) then SysUtils.DeleteFile(Temp);
  end;
end;

procedure SetDesktopWallpaper(const FileName: string);
var Desktop: IPhotoDesktopWallpaper; Status: HRESULT; WideFile: UnicodeString;
  Initialized: Boolean;
  procedure CheckHR(HR: HRESULT; const Action: string);
  begin
    if HR < 0 then raise Exception.CreateFmt('%s: HRESULT 0x%s', [Action, IntToHex(LongWord(HR), 8)]);
  end;
begin
  Status := CoInitializeEx(nil, COINIT_APARTMENTTHREADED);
  Initialized := Status >= 0;
  if not Initialized and (LongWord(Status) <> $80010106) then
    CheckHR(Status, UTF8String('Инициализация COM'));
  try
    CheckHR(CoCreateInstance(DesktopWallpaperCLSID, nil, CLSCTX_ALL,
      DesktopWallpaperIID, Desktop), UTF8String('Получение интерфейса рабочего стола'));
    CheckHR(Desktop.SetPosition(4), UTF8String('Режим заполнения экрана'));
    WideFile := UTF8Decode(FileName);
    CheckHR(Desktop.SetWallpaper(nil, PWideChar(WideFile)), UTF8String('Установка обоев'));
  finally
    Desktop := nil;
    if Initialized then CoUninitialize;
  end;
end;

end.
