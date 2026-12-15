Name "Sample Game"
OutFile "SampleSetup.exe"
InstallDir "$PROGRAMFILES64\Sample Game"
RequestExecutionLevel admin
SilentInstall silent
SilentUnInstall silent
Section
  SetOutPath "$INSTDIR"
  File /oname=SampleGame.exe bmp32.exe
  File /oname=helper-tool.exe pal8.exe
  SetOutPath "$INSTDIR\bin"
  SetShellVarContext all
  SetOutPath "$INSTDIR"
  CreateDirectory "$SMPROGRAMS\Sample Game"
  CreateShortcut "$SMPROGRAMS\Sample Game\Sample Game.lnk" "$INSTDIR\SampleGame.exe" "--from-shortcut"
  CreateShortcut "$SMPROGRAMS\Sample Game\Uninstall Sample Game.lnk" "$INSTDIR\uninstall.exe"
  WriteUninstaller "$INSTDIR\uninstall.exe"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\SampleGame" "DisplayName" "Sample Game"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\SampleGame" "UninstallString" '"$INSTDIR\uninstall.exe"'
SectionEnd
Section "Uninstall"
  Delete "$INSTDIR\uninstall.exe"
  DeleteRegKey HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\SampleGame"
SectionEnd
