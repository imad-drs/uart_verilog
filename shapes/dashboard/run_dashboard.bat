@echo off
rem Double-click to open the live dashboard (Zybo on COM4). Close this window to free COM4.
cd /d "%~dp0"
python -m pip install --quiet pyserial
python dashboard.py %*
pause
