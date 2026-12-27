Unicode true
Name "Text2Audio"
VIProductVersion "${APP_VERSION}.0"
VIAddVersionKey "ProductName" "Text2Audio"
VIAddVersionKey "ProductVersion" "${APP_VERSION}"
VIAddVersionKey "FileDescription" "Text2Audio Setup"
VIAddVersionKey "FileVersion" "${APP_VERSION}"
VIAddVersionKey "LegalCopyright" "Licensed under the MIT License"
OutFile "${OUTPUT}"
InstallDir "$LOCALAPPDATA\Programs\Text2Audio-Windows"
RequestExecutionLevel user
SetCompressor zlib
SetDatablockOptimize on
SetOverwrite off
ShowInstDetails show
ShowUninstDetails show

!include "x64.nsh"
!include "FileFunc.nsh"
!include "${MANIFEST}"
!define UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Text2Audio-Windows"
!define MARKER ".text2audio-windows"
!define UNINSTALLER "Uninstall Text2Audio.exe"
!define START_LINK "Text2Audio (Windows).lnk"

Var Mode
Var Owned

Page instfiles
UninstPage uninstConfirm
UninstPage instfiles

!macro Stop Text
  SetErrorLevel 1
  MessageBox MB_ICONSTOP "${Text}" /SD IDOK
  Abort
!macroend

!macro CheckDirectory Directory
  System::Call 'kernel32::GetFileAttributesW(w "${Directory}") i.r1'
  ${If} $1 != -1
    IntOp $1 $1 & 0x410
    ${If} $1 <> 0x10
      !insertmacro Stop "Text2Audio needs a regular folder. It cannot use ${Directory}."
    ${EndIf}
  ${EndIf}
!macroend

!macro CheckFileAbsent File
  System::Call 'kernel32::GetFileAttributesW(w "${File}") i.r1'
  ${If} $1 != -1
    !insertmacro Stop "Setup left an existing file in place: ${File}."
  ${EndIf}
!macroend

!macro RemoveFile File
  ${If} ${FileExists} "${File}"
    ClearErrors
    Delete "${File}"
    ${If} ${Errors}
      !insertmacro Stop "Close Text2Audio and try again. A program file is still in use."
    ${EndIf}
  ${EndIf}
!macroend

; Only enter real cache folders next to shipped Python sources.
!macro BeginBytecodeDirectory Directory
  System::Call 'kernel32::GetFileAttributesW(w "${Directory}") i.r1'
  IntOp $1 $1 & 0x410
  ${If} $1 = 0x10
!macroend

!macro EndBytecodeDirectory Directory
    RMDir "${Directory}"
  ${EndIf}
!macroend

!macro RemoveBytecodeFile File
  StrCpy $0 "${File}"
  Call un.RemoveMatchingBytecode
!macroend

!macro Ownership Prefix
Function ${Prefix}CheckOwnership
  System::Call 'kernel32::GetFullPathNameW(w "$INSTDIR", i ${NSIS_MAX_STRLEN}, w .r0, p 0) i.r1'
  ${If} $1 = 0
  ${OrIf} $1 >= ${NSIS_MAX_STRLEN}
    !insertmacro Stop "Choose a shorter folder path for Text2Audio."
  ${EndIf}
  StrCpy $INSTDIR $0
  ${GetRoot} "$INSTDIR" $2
  ${If} $2 == ""
  ${OrIf} $INSTDIR == $2
  ${OrIf} $INSTDIR == "$2\"
    !insertmacro Stop "Choose a folder for Text2Audio."
  ${EndIf}
  StrCpy $0 "$INSTDIR"
  ${Do}
    !insertmacro CheckDirectory "$0"
    ${GetParent} "$0" $0
  ${LoopUntil} $0 == ""
  StrCpy $Owned ""
  ClearErrors
  FileOpen $0 "$INSTDIR\${MARKER}" r
  ${IfNot} ${Errors}
    FileReadUTF16LE $0 $Owned
    FileClose $0
  ${EndIf}
FunctionEnd
!macroend

!insertmacro Ownership ""
!insertmacro Ownership "un."

Function .onInit
  ${IfNot} ${IsNativeAMD64}
    !insertmacro Stop "This setup needs an x64 Windows PC."
  ${EndIf}
  SetShellVarContext current
  ${GetParameters} $0
  ClearErrors
  ${GetOptions} $0 "/PORTABLE" $1
  ${IfNot} ${Errors}
    StrCpy $Mode "portable"
  ${Else}
    StrCpy $Mode "installed"
  ${EndIf}
  Call CheckOwnership
  StrCpy $0 "$LOCALAPPDATA\Programs\Text2Audio-Windows"
  ${If} $Mode == "portable"
  ${AndIf} $INSTDIR == $0
    !insertmacro Stop "Choose a separate folder for a portable copy of Text2Audio."
  ${ElseIf} $Mode == "installed"
  ${AndIf} $INSTDIR != $0
    !insertmacro Stop "Text2Audio Setup uses its own folder."
  ${EndIf}
  ${If} $Owned != "Text2Audio:$Mode:$INSTDIR"
    ${DirState} "$INSTDIR" $0
    ${If} $0 == 1
    ${OrIf} ${FileExists} "$INSTDIR\${MARKER}"
      !insertmacro Stop "This folder already contains files. Setup has left them in place. Choose an empty folder for a portable copy."
    ${EndIf}
  ${EndIf}
FunctionEnd

Section
  !insertmacro CheckPayloadDirectories
  !insertmacro CheckDirectory "$INSTDIR\user"
  !insertmacro CheckDirectory "$INSTDIR\models"
  ${If} $Owned == "Text2Audio:$Mode:$INSTDIR"
  ${AndIf} ${FileExists} "$INSTDIR\${UNINSTALLER}"
    ClearErrors
    ExecWait '"$INSTDIR\${UNINSTALLER}" /S /UPGRADE _?=$INSTDIR' $0
    ${If} ${Errors}
    ${OrIf} $0 != 0
      !insertmacro Stop "Close Text2Audio and run Setup again."
    ${EndIf}
    Delete "$INSTDIR\${UNINSTALLER}"
  ${EndIf}
  !insertmacro CheckPayloadFiles
  SetOutPath "$INSTDIR"
  ClearErrors
  FileOpen $0 "$INSTDIR\${MARKER}" w
  FileWriteUTF16LE $0 "Text2Audio:$Mode:$INSTDIR"
  FileClose $0
  WriteUninstaller "$INSTDIR\${UNINSTALLER}"
  ${If} ${Errors}
    !insertmacro Stop "Setup could not write to the Text2Audio folder."
  ${EndIf}

  DetailPrint "Copying Text2Audio and its audio tools..."
  ClearErrors
  File /r /x "*.pyc" "${PAYLOAD}\*"
  ${If} ${Errors}
    !insertmacro Stop "Setup could not copy every file. Close Text2Audio and run Setup again."
  ${EndIf}
  DetailPrint "Preparing your first voices. You only need the internet for this download."
  nsExec::ExecToLog '"$INSTDIR\python\python.exe" -B "$INSTDIR\app\windows_app.py" setup'
  Pop $0
  ${If} $0 != 0
    !insertmacro Stop "Open Setup again to continue.$\r$\nSetup log: $INSTDIR\user\logs\install.log"
  ${EndIf}

  SetOutPath "$INSTDIR"
  ${If} $Mode == "portable"
    CreateShortcut "$INSTDIR\Text2Audio (Windows).lnk" "$INSTDIR\python\python.exe" '-B "$INSTDIR\app\windows_app.py"'
  ${Else}
    CreateShortcut "$SMPROGRAMS\${START_LINK}" "$INSTDIR\python\python.exe" '-B "$INSTDIR\app\windows_app.py"'
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayName" "Text2Audio"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayVersion" "${APP_VERSION}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "UninstallString" '"$INSTDIR\${UNINSTALLER}"'
    WriteRegStr HKCU "${UNINSTALL_KEY}" "InstallLocation" "$INSTDIR"
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoModify" 1
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoRepair" 1
  ${EndIf}
SectionEnd

Function un.RemoveMatchingBytecode
  ; A matching name is insufficient. Check the bundled Python's four magic bytes.
  System::Call 'kernel32::GetFileAttributesW(w r0) i.r1'
  ${If} $1 = -1
    Return
  ${EndIf}
  IntOp $1 $1 & 0x410
  ${If} $1 <> 0
    Return
  ${EndIf}
  ClearErrors
  FileOpen $1 "$0" r
  ${If} ${Errors}
    Return
  ${EndIf}
  FileReadByte $1 $2
  FileReadByte $1 $3
  FileReadByte $1 $4
  FileReadByte $1 $5
  FileClose $1
  ${IfNot} ${Errors}
  ${AndIf} $2 = ${PYTHON_MAGIC_0}
  ${AndIf} $3 = ${PYTHON_MAGIC_1}
  ${AndIf} $4 = ${PYTHON_MAGIC_2}
  ${AndIf} $5 = ${PYTHON_MAGIC_3}
    !insertmacro RemoveFile "$0"
  ${EndIf}
  ClearErrors
FunctionEnd

Function un.RemoveProgramFiles
  SetOutPath "$TEMP"
  !insertmacro RemoveBytecode
  !insertmacro RemovePayload
FunctionEnd

Section "Uninstall"
  SetShellVarContext current
  Call un.CheckOwnership
  ${If} $Owned == "Text2Audio:portable:$INSTDIR"
    StrCpy $Mode "portable"
  ${ElseIf} $Owned == "Text2Audio:installed:$INSTDIR"
    StrCpy $Mode "installed"
  ${Else}
    !insertmacro Stop "This is not a Text2Audio Setup folder. Its files have been left in place."
  ${EndIf}
  !insertmacro CheckPayloadDirectories
  ${GetParameters} $3
  ClearErrors
  ${GetOptions} $3 "/UPGRADE" $0
  ${IfNot} ${Errors}
    Call un.RemoveProgramFiles
    Return
  ${EndIf}
  ${If} ${FileExists} "$INSTDIR\user\library\*.*"
    ${If} ${Silent}
      ${If} $Mode != "portable"
        Goto KeepBooks
      ${EndIf}
      ClearErrors
      ${GetOptions} $3 "/DELETEBOOKS" $0
      ${If} ${Errors}
        Goto KeepBooks
      ${EndIf}
    ${Else}
      MessageBox MB_YESNO|MB_ICONQUESTION|MB_DEFBUTTON2 "Delete the audiobooks made with this copy of Text2Audio?$\r$\nChoose No to keep them in $INSTDIR\user\library." /SD IDNO IDNO KeepBooks
    ${EndIf}
    ClearErrors
    ExecWait '"$INSTDIR\python\python.exe" -B "$INSTDIR\app\windows_app.py" remove-books' $0
    ${If} ${Errors}
    ${OrIf} $0 != 0
      !insertmacro Stop "The books could not all be removed. Close any open audiobooks and try again."
    ${EndIf}
  ${EndIf}
  KeepBooks:
  Call un.RemoveProgramFiles
  ${If} $Mode == "installed"
    Delete "$SMPROGRAMS\${START_LINK}"
    DeleteRegKey HKCU "${UNINSTALL_KEY}"
  ${Else}
    Delete "$INSTDIR\Text2Audio (Windows).lnk"
  ${EndIf}
  Delete "$INSTDIR\${UNINSTALLER}"
SectionEnd
