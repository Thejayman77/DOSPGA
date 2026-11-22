@echo off
echo Run ONCE per fresh menu-3 SD boot, with USB connected.
echo Do not run if another USB storage driver is already installed.
C:\USBPERF\DEVLD86.COM /H /A /V /DD C:\USBPERF\UCONT.SYS
if errorlevel 255 goto failed
if errorlevel 5 goto otherdrive
if errorlevel 4 goto mounted
goto otherdrive
:mounted
echo Check the loader reported upper memory, then run MEM /C /P.
echo D: is mounted. Do not load another USB storage driver.
goto end
:otherdrive
echo Unexpected drive assignment; report output. Do not load another driver.
goto end
:failed
echo Driver load failed; report output before taking further action.
:end
