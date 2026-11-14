program ExportSchedulerXML;

{$APPTYPE CONSOLE}
{$I ..\common\photocompiler.inc}

uses PhotoCompat, Classes, SysUtils, PhotoCore, PhotoScheduleXML;

procedure Save(const Name, XML: string);
var Stream: TFileStream; Text: WideString; BOM: Word;
begin
  Text := PhotoWide(XML);
  BOM := $FEFF;
  Stream := TFileStream.Create(IncludeTrailingPathDelimiter(ParamStr(1)) + Name, fmCreate);
  try
    Stream.WriteBuffer(BOM, SizeOf(BOM));
    Stream.WriteBuffer(Text[1], Length(Text) * SizeOf(WideChar));
  finally Stream.Free; end;
end;

begin
  if ParamCount <> 1 then Halt(2);
  ForceDirectories(ParamStr(1));
  Save('session.xml', SessionTaskXML('C:\My Photos & App\PhotoWallpaper.exe',
    'C:\My Photos & App', 'S-1-5-21-111-222-333-1001'));
  Save('tray.xml', TrayTaskXML('C:\My Photos & App\PhotoWallpaper.exe',
    'C:\My Photos & App', 'S-1-5-21-111-222-333-1001'));
  Save('daily.xml', CheckTaskXML('C:\My Photos & App\PhotoWallpaper.exe',
    'C:\My Photos & App', 'S-1-5-21-111-222-333-1001', cmDaily, EncodeDate(2026, 10, 29)));
  Save('three-hours.xml', CheckTaskXML('C:\My Photos & App\PhotoWallpaper.exe',
    'C:\My Photos & App', 'S-1-5-21-111-222-333-1001', cmThreeHours, EncodeDate(2026, 10, 29) + 0.5));
end.
