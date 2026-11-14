@echo off
setlocal
cd /d "%~dp0"
if not "%~1"=="" set "D7BIN=%~1"
if not defined D7BIN if exist "%ProgramFiles(x86)%\Borland\Delphi7\Bin\dcc32.exe" set "D7BIN=%ProgramFiles(x86)%\Borland\Delphi7\Bin"
if not defined D7BIN if exist "%ProgramFiles%\Borland\Delphi7\Bin\dcc32.exe" set "D7BIN=%ProgramFiles%\Borland\Delphi7\Bin"
if not exist "%D7BIN%\dcc32.exe" (
  echo Usage: build.cmd "C:\Borland\Delphi7\Bin"
  exit /b 1
)
if not exist ..\..\build\delphi7 mkdir ..\..\build\delphi7
if not exist ..\..\bin\delphi7 mkdir ..\..\bin\delphi7
"%D7BIN%\dcc32.exe" -B PhotoWallpaper.dpr
exit /b %errorlevel%
