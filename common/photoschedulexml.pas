unit PhotoScheduleXML;

{$I photocompiler.inc}

interface

uses PhotoCompat, SysUtils, PhotoCore;

function SessionTaskXML(const Exe, WorkDir, SID: string): string;
function TrayTaskXML(const Exe, WorkDir, SID: string): string;
function CheckTaskXML(const Exe, WorkDir, SID: string; Mode: TChangeMode;
  NextRunLocal: TDateTime): string;

implementation

uses PhotoScheduleTasks;

function X(const S: string): string;
begin
  Result := StringReplace(S, '&', '&amp;', [rfReplaceAll]);
  Result := StringReplace(Result, '<', '&lt;', [rfReplaceAll]);
  Result := StringReplace(Result, '>', '&gt;', [rfReplaceAll]);
  Result := StringReplace(Result, '"', '&quot;', [rfReplaceAll]);
  Result := StringReplace(Result, '''', '&apos;', [rfReplaceAll]);
end;

function TaskXML(const Exe, WorkDir, SID, Triggers, Arguments, TimeLimit: string): string;
begin
  Result := '<?xml version="1.0" encoding="UTF-16"?>' + sLineBreak +
    '<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">' +
    '<RegistrationInfo><Description>' + X(PhotoTaskDescription) + '</Description></RegistrationInfo>' +
    '<Triggers>' + Triggers + '</Triggers>' +
    '<Principals><Principal id="CurrentUser"><UserId>' + X(SID) + '</UserId>' +
    '<LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>' +
    '<Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>' +
    '<DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>' +
    '<StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>' +
    '<AllowHardTerminate>true</AllowHardTerminate><StartWhenAvailable>false</StartWhenAvailable>' +
    '<RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>' +
    '<IdleSettings><StopOnIdleEnd>false</StopOnIdleEnd><RestartOnIdle>false</RestartOnIdle></IdleSettings>' +
    '<AllowStartOnDemand>true</AllowStartOnDemand><Enabled>true</Enabled>' +
    '<Hidden>false</Hidden><RunOnlyIfIdle>false</RunOnlyIfIdle><WakeToRun>false</WakeToRun>' +
    '<ExecutionTimeLimit>' + TimeLimit + '</ExecutionTimeLimit><Priority>7</Priority></Settings>' +
    '<Actions Context="CurrentUser"><Exec><Command>' + X(Exe) + '</Command>' +
    '<Arguments>' + X(Arguments) + '</Arguments>' +
    '<WorkingDirectory>' + X(WorkDir) + '</WorkingDirectory></Exec></Actions></Task>';
end;

function SessionTaskXML(const Exe, WorkDir, SID: string): string;
var Triggers, Query: string;
begin
  Query := '<QueryList><Query Id="0" Path="System"><Select Path="System">' +
    '*[System[Provider[@Name=''Microsoft-Windows-Power-Troubleshooter''] and EventID=1]]' +
    '</Select></Query></QueryList>';
  Triggers := '<LogonTrigger><Enabled>true</Enabled><UserId>' + X(SID) +
    '</UserId><Delay>PT10S</Delay></LogonTrigger>' +
    '<EventTrigger><Enabled>true</Enabled><Subscription>' + X(Query) +
    '</Subscription><Delay>PT10S</Delay></EventTrigger>';
  Result := TaskXML(Exe, WorkDir, SID, Triggers, '--auto --reason=session', 'PT10M');
end;

function TrayTaskXML(const Exe, WorkDir, SID: string): string;
var Triggers: string;
begin
  Triggers := '<LogonTrigger><Enabled>true</Enabled><UserId>' + X(SID) +
    '</UserId><Delay>PT10S</Delay></LogonTrigger>';
  Result := TaskXML(Exe, WorkDir, SID, Triggers, '--tray', 'PT0S');
end;

function CheckTaskXML(const Exe, WorkDir, SID: string; Mode: TChangeMode;
  NextRunLocal: TDateTime): string;
var Triggers: string;
begin
  Triggers := '<SessionStateChangeTrigger><Enabled>true</Enabled>' +
    '<UserId>' + X(SID) + '</UserId><Delay>PT20S</Delay>' +
    '<StateChange>SessionUnlock</StateChange></SessionStateChangeTrigger>';
  if Mode = cmThreeHours then
    Triggers := Triggers + '<TimeTrigger><Enabled>true</Enabled>' +
      '<StartBoundary>' + FormatDateTime('yyyy-mm-dd"T"hh:nn:ss', NextRunLocal) + '</StartBoundary>' +
      '<Repetition><Interval>PT3H</Interval>' +
      '<StopAtDurationEnd>false</StopAtDurationEnd></Repetition></TimeTrigger>';
  Result := TaskXML(Exe, WorkDir, SID, Triggers, '--auto --reason=check', 'PT10M');
end;

end.
