@echo off
title eye-eye screen-off self check
echo.
echo  ============================================================
echo   eye-eye   screen-off self check
echo   includes a REAL 70-second screen-off test
echo  ============================================================
echo.
echo   What happens after you press a key:
echo.
echo     0) Any running eye-eye is closed and restarted
echo     1) A FAKE sleep/wake message is sent  (screen stays on)
echo     2) It asks you to click "Start" in the eye-eye window
echo        -- please click it within 60 seconds, this matters --
echo     3) It REALLY turns your monitor off for 70 seconds
echo.
echo   About step 3 - do not panic:
echo     - the screen WILL go completely black for 70 seconds
echo     - the script turns it back on by itself
echo     - moving the mouse also wakes it up
echo     - nothing is broken, just wait it out
echo.
echo   Total time: about 3 minutes. Keep this window open.
echo.
pause
echo.

set "PYEXE=C:\Users\98727\.workbuddy\binaries\python\versions\3.13.12\python.exe"
if not exist "%PYEXE%" set "PYEXE=py"

"%PYEXE%" "D:\dev\verify_screen_off.py" --start --real-long

echo.
echo  ============================================================
echo   Done.  Keep this window open, or copy the text above
echo   to share the result.
echo  ============================================================
echo.
pause
