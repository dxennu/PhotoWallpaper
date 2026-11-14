program DFMCheck;

{$APPTYPE CONSOLE}
{$I ..\common\photocompiler.inc}

uses Classes, SysUtils;

var Source: TFileStream; Binary: TMemoryStream;
begin
  if ParamCount <> 1 then Halt(2);
  Source := TFileStream.Create(ParamStr(1), fmOpenRead or fmShareDenyWrite);
  Binary := TMemoryStream.Create;
  try
    ObjectTextToBinary(Source, Binary);
    WriteLn('DFM syntax OK: ', Binary.Size, ' bytes');
  finally
    Binary.Free;
    Source.Free;
  end;
end.
