program PhotoWallpaper;

{$mode delphi}{$H+}{$codepage utf8}
{$IFNDEF WINDOWS}{$FATAL Build this application for Windows.}{$ENDIF}

uses
  Interfaces, Forms, LazUTF8, MainForm, PhotoStartup;

{$R *.res}

begin
  RunPhotoApplication;
end.
