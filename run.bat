@echo off
REM Usage: run.bat setup.json commands.jsonl > results.jsonl
if exist "%~dp0core\build\run.exe" (
  "%~dp0core\build\run.exe" %*
) else (
  dart "%~dp0core\bin\run.dart" %*
)
