@echo off
setlocal
cd /d "%~dp0.."
if not "%~1"=="" set "D7BIN=%~1"
if not defined D7BIN if exist "%ProgramFiles(x86)%\Borland\Delphi7\Bin\dcc32.exe" set "D7BIN=%ProgramFiles(x86)%\Borland\Delphi7\Bin"
if not defined D7BIN if exist "%ProgramFiles%\Borland\Delphi7\Bin\dcc32.exe" set "D7BIN=%ProgramFiles%\Borland\Delphi7\Bin"
if not exist "%D7BIN%\dcc32.exe" (
  echo Usage: tests\run-tests-delphi7.cmd "C:\Borland\Delphi7\Bin"
  exit /b 1
)
set "TESTOUT=build\tests-delphi7"
if not exist "%TESTOUT%" mkdir "%TESTOUT%"
for %%T in (core_tests schedule_tasks_tests index_save_tests windows_units_check dfm_check export_scheduler_xml) do (
  "%D7BIN%\dcc32.exe" -B -$Q+ -$R+ -Ucommon -Icommon -N"%TESTOUT%" -E"%TESTOUT%" "tests\%%T.dpr"
  if errorlevel 1 exit /b 1
)
"%TESTOUT%\core_tests.exe"
if errorlevel 1 exit /b 1
"%TESTOUT%\schedule_tasks_tests.exe"
if errorlevel 1 exit /b 1
"%TESTOUT%\index_save_tests.exe"
if errorlevel 1 exit /b 1
"%TESTOUT%\windows_units_check.exe"
if errorlevel 1 exit /b 1
"%TESTOUT%\dfm_check.exe" ui\mainform.dfm
if errorlevel 1 exit /b 1
"%TESTOUT%\export_scheduler_xml.exe" "%TESTOUT%\xml"
exit /b %errorlevel%
