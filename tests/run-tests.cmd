@echo off
setlocal
cd /d "%~dp0.."
rem Run from a shell where fpc.exe from Lazarus is in PATH.
where fpc >nul 2>nul
if errorlevel 1 (
  echo fpc.exe not found. Add the Lazarus FPC bin directory to PATH for this shell.
  exit /b 1
)
if not exist tests\build mkdir tests\build
fpc -Fusrc -FUtests\build -FEtests\build -gl -Criot -Sa tests\core_tests.lpr
if errorlevel 1 exit /b 1
tests\build\core_tests.exe
exit /b %errorlevel%
