@echo off
rem Mount the first USB flash drive as the next free drive letter (read/write).
rem /H loads the driver into upper memory (USE!UMBS) when a block is free, so
rem large games keep their conventional memory. "Loaded at:" A000 or above = upper.
C:\DOSPGA\DEVLD86 /H /A /V /DD C:\DOSPGA\UREAD.SYS
