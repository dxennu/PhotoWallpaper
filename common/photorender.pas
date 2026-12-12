unit PhotoRender;

{$I photocompiler.inc}
{$IFDEF FPC}{$PACKRECORDS C}{$ENDIF}

interface

uses PhotoCompat, SysUtils, PhotoCore;

procedure RenderWallpaper(const Photo: TPhoto; const TargetFile: string);
procedure SetDesktopWallpaper(const FileName: string);
function PhotoCaption(const Photo: TPhoto): string;

implementation

uses Windows, Registry, Math, PhotoStorage;

type
  TStartupInput = record
    Version: LongWord;
    DebugCallback: Pointer;
    SuppressBackgroundThread, SuppressExternalCodecs: LongBool;
  end;
  TRectF = record X, Y, Width, Height: Single; end;

const
  BmpEncoder: TGUID = '{557CF400-1A04-11D3-9A73-0000F81EF32E}';
  Rotation: array[1..8] of Integer = (0, 4, 2, 6, 5, 1, 7, 3);

function GdiplusStartup(out Token: TPhotoUInt; Input, Output: Pointer): Integer; stdcall; external 'gdiplus.dll';
procedure GdiplusShutdown(Token: TPhotoUInt); stdcall; external 'gdiplus.dll';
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
function GdipSetStringFormatAlign(Format: Pointer; Alignment: Integer): Integer; stdcall; external 'gdiplus.dll';
function GdipSetStringFormatLineAlign(Format: Pointer; Alignment: Integer): Integer; stdcall; external 'gdiplus.dll';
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
  if Status <> 0 then raise Exception.CreateFmt(PhotoText('%s: ошибка GDI+ %d'), [Action, Status]);
end;

function PhotoCaption(const Photo: TPhoto): string;
begin
  Result := FormatDateTime('dd.mm.yyyy', Photo.TakenAt) + PhotoText(' · ') +
    ExtractFileName(ExcludeTrailingPathDelimiter(ExtractFilePath(Photo.FileName)));
end;

procedure RenderWallpaper(const Photo: TPhoto; const TargetFile: string);
var
  Input: TStartupInput; Token: TPhotoUInt;
  Source, Bitmap, Graphics, Family, Font, Brush, TextFormat: Pointer;
  W, H: Integer; SW, SH: UINT;
  SourceWidth, SourceHeight, X, Y, FontSize, Margin: Single;
  Layout: TRectF; Text, WideFile: WideString;
  Temp: string;
begin
  W := GetSystemMetrics(SM_CXSCREEN);
  H := GetSystemMetrics(SM_CYSCREEN);
  if (W <= 0) or (H <= 0) then raise Exception.Create(PhotoText('Не удалось определить размер монитора'));
  FillChar(Input, SizeOf(Input), 0);
  Input.Version := 1;
  Check(GdiplusStartup(Token, @Input, nil), PhotoText('Инициализация обработки изображения'));
  Source := nil; Bitmap := nil; Graphics := nil; Family := nil;
  Font := nil; Brush := nil; TextFormat := nil;
  Temp := TargetFile + '.new';
  try
    WideFile := PhotoWide(Photo.FileName);
    Check(GdipLoadImageFromFile(PWideChar(WideFile), Source), PhotoText('Открытие изображения'));
    Check(GdipGetImageWidth(Source, SW), PhotoText('Ширина изображения'));
    Check(GdipGetImageHeight(Source, SH), PhotoText('Высота изображения'));
    if (SW = 0) or (SH = 0) or (Int64(SW) * SH > 150000000) then
      raise Exception.Create(PhotoText('Недопустимый размер изображения (максимум 150 мегапикселей)'));
    Check(GdipImageRotateFlip(Source, Rotation[Photo.Orientation]), PhotoText('Поворот по EXIF'));
    Check(GdipGetImageWidth(Source, SW), PhotoText('Ширина после поворота'));
    Check(GdipGetImageHeight(Source, SH), PhotoText('Высота после поворота'));
    SourceWidth := SW;
    SourceHeight := SH;
    if SourceWidth / SourceHeight > W / H then SourceWidth := SourceHeight * W / H
    else SourceHeight := SourceWidth * H / W;
    X := (SW - SourceWidth) / 2;
    Y := (SH - SourceHeight) / 2;
    Check(GdipCreateBitmapFromScan0(W, H, 0, $26200A, nil, Bitmap), PhotoText('Создание копии'));
    Check(GdipGetImageGraphicsContext(Bitmap, Graphics), PhotoText('Создание холста'));
    { Flatten PNG transparency onto an opaque black wallpaper background. }
    Check(GdipGraphicsClear(Graphics, $FF000000), PhotoText('Подготовка холста'));
    Check(GdipSetInterpolationMode(Graphics, 7), PhotoText('Качество масштабирования'));
    Check(GdipSetPixelOffsetMode(Graphics, 2), PhotoText('Выравнивание пикселей'));
    Check(GdipDrawImageRectRect(Graphics, Source, 0, 0, W, H,
      X, Y, SourceWidth, SourceHeight, 2, nil, nil, nil), PhotoText('Масштабирование изображения'));
    Check(GdipCreateFontFamilyFromName(PWideChar(WideString('Segoe UI')), nil, Family), PhotoText('Шрифт'));
    FontSize := Max(18, H / 54);
    Margin := Max(12, H / 54);
    Check(GdipCreateFont(Family, FontSize, 0, 2, Font), PhotoText('Создание шрифта'));
    Check(GdipCreateSolidFill($FF000000, Brush), PhotoText('Цвет текста'));
    Check(GdipCreateStringFormat($1000, 0, TextFormat), PhotoText('Формат строки'));
    Check(GdipSetStringFormatTrimming(TextFormat, 3), PhotoText('Ограничение длины подписи'));
    Check(GdipSetTextRenderingHint(Graphics, 4), PhotoText('Сглаживание текста'));
    Check(GdipSetStringFormatAlign(TextFormat, 1), PhotoText('Выравнивание подписи по центру'));
    Check(GdipSetStringFormatLineAlign(TextFormat, 2), PhotoText('Выравнивание подписи по нижнему краю'));
    { Center the caption at 75% of screen width, near the bottom edge. }
    Layout.X := W / 2 + Margin;
    Layout.Y := H - Margin - 2 * FontSize;
    Layout.Width := W / 2 - 2 * Margin;
    Layout.Height := 2 * FontSize;
    Text := PhotoWide(PhotoCaption(Photo));
    Check(GdipDrawString(Graphics, PWideChar(Text), Length(Text), Font,
      @Layout, TextFormat, Brush), PhotoText('Нанесение подписи'));
    { No background rectangle is drawn: only black glyphs are composited. }
    GdipDeleteGraphics(Graphics); Graphics := nil;
    WideFile := PhotoWide(Temp);
    Check(GdipSaveImageToFile(Bitmap, PWideChar(WideFile), @BmpEncoder, nil), PhotoText('Сохранение копии'));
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
var Reg: TRegistry; WideFile: WideString;
begin
  { The bitmap is already cropped to the physical screen size. Center it without tiling. }
  Reg := TRegistry.Create(KEY_READ or KEY_WRITE);
  try
    Reg.RootKey := HKEY_CURRENT_USER;
    if not Reg.OpenKey('Control Panel\Desktop', False) then
      raise Exception.Create('Cannot open desktop settings');
    Reg.WriteString('WallpaperStyle', '0');
    Reg.WriteString('TileWallpaper', '0');
  finally Reg.Free; end;
  WideFile := PhotoWide(ExpandFileName(FileName));
  if not SystemParametersInfoW(SPI_SETDESKWALLPAPER, 0, PWideChar(WideFile),
    SPIF_UPDATEINIFILE or SPIF_SENDWININICHANGE) then RaiseLastOSError;
end;

end.
