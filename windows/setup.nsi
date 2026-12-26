Unicode true
Name "Text2Audio"
OutFile "${OUTPUT}"
InstallDir "$LOCALAPPDATA\Programs\Text2Audio"
RequestExecutionLevel user
SetCompressor zlib
SetDatablockOptimize on
ShowInstDetails show
ShowUninstDetails show

!include "x64.nsh"
!include "FileFunc.nsh"
!define UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Text2Audio"

Var Portable

Page instfiles
UninstPage uninstConfirm
UninstPage instfiles

Function .onInit
  ${IfNot} ${IsNativeAMD64}
    MessageBox MB_ICONSTOP "This setup needs an x64 Windows PC."
    Abort
  ${EndIf}
  ${GetParameters} $0
  ClearErrors
  ${GetOptions} $0 "/PORTABLE" $1
  ${IfNot} ${Errors}
    ${If} $INSTDIR == "$LOCALAPPDATA\Programs\Text2Audio"
      MessageBox MB_ICONSTOP "Choose a separate folder for a portable copy of Text2Audio." /SD IDOK
      Abort
    ${EndIf}
    StrCpy $Portable "yes"
  ${EndIf}
  SetShellVarContext current
FunctionEnd

Section
  SetOutPath "$INSTDIR"
  DetailPrint "Copying Text2Audio and its audio tools..."
  File /r /x "*.pyc" "${PAYLOAD}\*"
  WriteUninstaller "$INSTDIR\Uninstall Text2Audio.exe"
  ${If} $Portable == "yes"
    FileOpen $0 "$INSTDIR\portable-install" w
    FileClose $0
  ${Else}
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayName" "Text2Audio"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "UninstallString" '"$INSTDIR\Uninstall Text2Audio.exe"'
    WriteRegStr HKCU "${UNINSTALL_KEY}" "InstallLocation" "$INSTDIR"
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoModify" 1
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoRepair" 1
  ${EndIf}

  DetailPrint "Preparing your first voices. You only need the internet for this download."
  nsExec::ExecToLog '"$INSTDIR\python\python.exe" "$INSTDIR\app\windows_app.py" setup'
  Pop $0
  ${If} $0 != 0
    SetErrorLevel 1
    MessageBox MB_ICONSTOP "Setup stopped. Check the message in the setup window, then open Setup again to continue.$\r$\nSetup log: $INSTDIR\user\logs\install.log" /SD IDOK
    Abort "Text2Audio setup stopped."
  ${EndIf}

  SetOutPath "$INSTDIR"
  ${If} $Portable == "yes"
    CreateShortcut "$INSTDIR\Text2Audio.lnk" "$INSTDIR\python\python.exe" '"$INSTDIR\app\windows_app.py"'
  ${Else}
    CreateShortcut "$SMPROGRAMS\Text2Audio.lnk" "$INSTDIR\python\python.exe" '"$INSTDIR\app\windows_app.py"'
    CreateShortcut "$DESKTOP\Text2Audio.lnk" "$INSTDIR\python\python.exe" '"$INSTDIR\app\windows_app.py"'
  ${EndIf}
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  ${IfNot} ${FileExists} "$INSTDIR\portable-install"
    Delete "$SMPROGRAMS\Text2Audio.lnk"
    Delete "$DESKTOP\Text2Audio.lnk"
    DeleteRegKey HKCU "${UNINSTALL_KEY}"
  ${EndIf}
  Delete "$INSTDIR\Text2Audio.lnk"
  Delete "$INSTDIR\portable-install"
  RMDir /r "$INSTDIR\app"
  RMDir /r "$INSTDIR\python"
  RMDir /r "$INSTDIR\audio"
  RMDir /r "$INSTDIR\models"
  RMDir /r "$INSTDIR\downloads"
  ${If} ${FileExists} "$INSTDIR\user\library\*.*"
    MessageBox MB_YESNO|MB_ICONQUESTION|MB_DEFBUTTON2 "Delete the audiobooks made with this copy of Text2Audio?$\r$\nChoose No to keep them in $INSTDIR\user\library." /SD IDNO IDNO KeepBooks
    RMDir /r "$INSTDIR\user\library"
  ${EndIf}
  KeepBooks:
  Delete "$INSTDIR\Uninstall Text2Audio.exe"
  RMDir "$INSTDIR"
SectionEnd
