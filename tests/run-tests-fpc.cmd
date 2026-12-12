@echo off
setlocal
cd /d "%~dp0.."
set "FPCCMD=fpc.exe"
if not "%~1"=="" set "FPCCMD=%~1"
"%FPCCMD%" -iV >nul 2>&1
if errorlevel 1 (
  echo Usage: tests\run-tests-fpc.cmd "C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe"
  exit /b 1
)
set "TESTOUT=build\tests-fpc"
if not exist "%TESTOUT%" mkdir "%TESTOUT%"
for %%T in (core_tests schedule_tasks_tests index_save_tests windows_units_check dfm_check export_scheduler_xml) do (
  "%FPCCMD%" -B -Cr -Co -Ci -gl -Fucommon -Ficommon -FU"%TESTOUT%" -FE"%TESTOUT%" "tests\%%T.dpr"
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
