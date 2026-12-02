@echo off
set "PROJECT=C:\Users\SAMEER BHARITKAR\Documents\VR_Autonomous_Vehicle\autonomous-vehicle"
set "GODOT=C:\Users\SAMEER BHARITKAR\Documents\Godot\Godot_v4.7.2-stable_win64.exe"

start "Autopilot Server" cmd /k call C:\anaconda3\condabin\conda.bat activate vr_av ^& cd /d "%PROJECT%" ^& python simulation_server.py

timeout /t 2 /nobreak >nul

start "" "%GODOT%" --path "%PROJECT%"