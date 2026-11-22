@echo off
if not exist C:\FDCONFIG.PQ0 goto missing
copy /b C:\FDCONFIG.PQ0 C:\FDCONFIG.SYS
if errorlevel 1 goto failed
echo Original FDCONFIG.SYS restored. Reboot to use it.
goto end
:missing
echo Original backup missing. No changes made.
goto end
:failed
echo Restore failed; report the copy error.
:end
