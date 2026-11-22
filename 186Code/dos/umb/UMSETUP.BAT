@echo off
rem Run from the USB root. Install only once; retain the original startup file.
if not exist C:\FDCONFIG.SYS goto missing
if exist C:\FDCONFIG.PQ0 goto already
if not exist USEUMB.SYS goto missing
if not exist UMBADD.TXT goto missing
if not exist UMREST.BAT goto missing
if not exist UCONTH.BAT goto missing
if not exist C:\PQMEM\NUL md C:\PQMEM
copy /b USEUMB.SYS C:\PQMEM\USEUMB.SYS
if errorlevel 1 goto failed
copy /b UMBADD.TXT C:\PQMEM\UMBADD.TXT
if errorlevel 1 goto failed
copy /b UMREST.BAT C:\PQMEM\UMREST.BAT
if errorlevel 1 goto failed
copy /b UCONTH.BAT C:\PQMEM\UCONTH.BAT
if errorlevel 1 goto failed
copy /b C:\FDCONFIG.SYS C:\FDCONFIG.PQ0
if errorlevel 1 goto failed
copy /b C:\FDCONFIG.SYS+C:\PQMEM\UMBADD.TXT C:\PQMEM\FDCONFIG.NEW
if errorlevel 1 goto failed
copy /b C:\PQMEM\FDCONFIG.NEW C:\FDCONFIG.SYS
if errorlevel 1 goto restore
echo Installed optional boot menu 3. Default and choices 1/2 are unchanged.
echo Remove USB, warm reboot, and select 3. Run MEM /C /P and PQ1 from C:.
echo Do not load UCONT until the first PQ1 memory test is complete.
goto end
:restore
copy /b C:\FDCONFIG.PQ0 C:\FDCONFIG.SYS
:failed
echo Setup failed. Report the preceding output before rebooting.
goto end
:already
echo Original backup C:\FDCONFIG.PQ0 already exists; no changes made.
goto end
:missing
echo Missing input file. Run UMSETUP from the USB root; no config changed.
:end
