@echo off
rem To-do widget launcher. All logic is in launch.ps1 (update swap, start, rollback).
start "" /min powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0launch.ps1"
