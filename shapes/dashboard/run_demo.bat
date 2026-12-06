@echo off
rem Double-click to try the dashboard with fake data (no board needed).
cd /d "%~dp0"
python dashboard.py --demo
pause
