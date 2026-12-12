unit MainForm;

{$I photocompiler.inc}

interface

uses PhotoCompat, Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, Grids,
  {$IFNDEF FPC}
  Messages,
  {$ENDIF}
  PhotoCore, PhotoIndexer, PhotoPlatform;

type
  TMainWindow = class(TForm)
    AddFolderButton: TButton;
    EnableAutoButton: TButton;
    DisableAutoButton: TButton;
    CancelIndexButton: TButton;
    ChangeButton: TButton;
    CurrentFolderEdit: TEdit;
    DatesGrid: TStringGrid;
    DatesGroup: TGroupBox;
    FolderGroup: TGroupBox;
    FolderList: TListBox;
    HeadingLabel: TLabel;
    IndexButton: TButton;
    IndexGroup: TGroupBox;
    IndexInfoLabel: TLabel;
    LogButton: TButton;
    ModeCombo: TComboBox;
    RandomFromAllCheck: TCheckBox;
    ModeLabel: TLabel;
    ProgressBar: TProgressBar;
    ProgressLabel: TLabel;
    ProgressTimer: TTimer;
    RemoveFolderButton: TButton;
    SaveButton: TButton;
    ScheduleGroup: TGroupBox;
    StatusMemo: TMemo;
    SubtitleLabel: TLabel;
    TotalLabel: TLabel;
    procedure EnableAutoButtonClick(Sender: TObject);
    procedure DisableAutoButtonClick(Sender: TObject);
    procedure AddFolderButtonClick(Sender: TObject);
    procedure CancelIndexButtonClick(Sender: TObject);
    procedure ChangeButtonClick(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure IndexButtonClick(Sender: TObject);
    procedure LogButtonClick(Sender: TObject);
    procedure ProgressTimerTimer(Sender: TObject);
    procedure RemoveFolderButtonClick(Sender: TObject);
    procedure SaveButtonClick(Sender: TObject);
  private
    FIndex: TPhotoIndex;
    FWorker: TIndexThread;
    FIndexLock: TAppMutex;
    FCloseAfterIndex, FAutoEnabled: Boolean;
    procedure RefreshIndex;
    procedure SetBusy(Value: Boolean);
    procedure Status(const AText: string);
    procedure StoreConfiguration(AutoEnabled: Boolean);
    procedure RefreshAutoStatus;
    {$IFNDEF FPC}
  protected
    procedure WndProc(var Message: TMessage); override;
    {$ENDIF}
  end;

var MainWindow: TMainWindow;

implementation

uses Windows,
  {$IFNDEF FPC}
  FileCtrl,
  {$ENDIF}
  ShellApi, PhotoStorage, PhotoScheduler, PhotoEngine;

{$IFDEF FPC}
{$R *.lfm}
{$ELSE}
{$R *.dfm}
{$ENDIF}

procedure TMainWindow.Status(const AText: string);
begin
  StatusMemo.Text := AText;
end;

procedure TMainWindow.FormCreate(Sender: TObject);
var Settings: TAppSettings;
begin
  DatesGrid.Cells[0, 0] := PhotoText('Дата');
  DatesGrid.Cells[1, 0] := PhotoText('Фотографий');
  FIndex := TPhotoIndex.Create;
  ModeCombo.ItemIndex := 0;
  try
    Settings := LoadSettings;
    try
      FolderList.Items.Assign(Settings.Folders);
      ModeCombo.ItemIndex := Ord(Settings.Mode);
      RandomFromAllCheck.Checked := Settings.RandomFromAll;
      FAutoEnabled := Settings.AutoEnabled;
    finally Settings.Free; end;
    FreeAndNil(FIndex);
    FIndex := LoadIndex(AppFile(IndexName));
    if FIndex.Count = 0 then
      Status(PhotoText('Добавьте папки с фотографиями и нажмите «Проиндексировать фото».'))
    else Status(PhotoText('Индекс загружен. Сканирование папок выполняется только по кнопке.'));
  except
    on E: Exception do
    begin
      if FIndex = nil then FIndex := TPhotoIndex.Create;
      Status(PhotoText('Ошибка чтения данных: ') + E.Message);
      LogMessage(StatusMemo.Text);
    end;
  end;
  RefreshIndex;
  SetBusy(False);
  RefreshAutoStatus;
end;

procedure TMainWindow.RefreshAutoStatus;
begin
  if FAutoEnabled then
    ScheduleGroup.Caption := PhotoText('Автоматическая смена — задания включены')
  else ScheduleGroup.Caption := PhotoText('Автоматическая смена — задания выключены');
end;

{$IFNDEF FPC}
procedure TMainWindow.WndProc(var Message: TMessage);
begin
  { VCL may ask CloseQuery while indexing. Allow Windows to end the session. }
  if Message.Msg = WM_QUERYENDSESSION then
  begin
    Message.Result := 1;
    Exit;
  end;
  inherited WndProc(Message);
end;
{$ENDIF}

procedure TMainWindow.FormDestroy(Sender: TObject);
begin
  FWorker.Free;
  FIndexLock.Free;
  FIndex.Free;
end;

procedure TMainWindow.RefreshIndex;
var D: Integer;
begin
  {$IFDEF FPC}DatesGrid.BeginUpdate;{$ELSE}DatesGrid.Perform(WM_SETREDRAW, 0, 0);{$ENDIF}
  try
    DatesGrid.RowCount := CalendarDays + 2;
    DatesGrid.Cells[0, 1] := PhotoText('Без даты');
    DatesGrid.Cells[1, 1] := IntToStr(FIndex.UndatedCount);
    for D := 1 to CalendarDays do
    begin
      DatesGrid.Cells[0, D + 1] := FormatDateTime('dd.mm', CalendarDate(D));
      DatesGrid.Cells[1, D + 1] := IntToStr(FIndex.DayCount(D));
    end;
    if (FIndex.DatedCount = 0) and (FIndex.UndatedCount > 0) then DatesGrid.Row := 1
    else DatesGrid.Row := DateCalendarDay(Date) + 1;
  finally
    {$IFDEF FPC}
    DatesGrid.EndUpdate;
    {$ELSE}
    DatesGrid.Perform(WM_SETREDRAW, 1, 0);
    DatesGrid.Invalidate;
    {$ENDIF}
  end;
  TotalLabel.Caption := Format(PhotoText('В индексе: %d') + sLineBreak +
    PhotoText('С датой: %d') + sLineBreak + PhotoText('Без даты: %d'),
    [FIndex.Count, FIndex.DatedCount, FIndex.UndatedCount]);
  if FIndex.IndexedAt = '' then IndexInfoLabel.Caption := PhotoText('Индекс ещё не создан')
  else IndexInfoLabel.Caption := PhotoText('Последняя индексация: ') + StringReplace(FIndex.IndexedAt, 'T', ' ', []);
end;

procedure TMainWindow.SetBusy(Value: Boolean);
begin
  AddFolderButton.Enabled := not Value;
  RemoveFolderButton.Enabled := not Value;
  IndexButton.Enabled := not Value;
  SaveButton.Enabled := not Value;
  ChangeButton.Enabled := not Value;
  ModeCombo.Enabled := not Value;
  RandomFromAllCheck.Enabled := not Value;
  EnableAutoButton.Enabled := not Value;
  CancelIndexButton.Enabled := Value;
  ProgressBar.Visible := Value;
  {$IFNDEF FPC}
  if Value then
    SetWindowLong(ProgressBar.Handle, GWL_STYLE,
      GetWindowLong(ProgressBar.Handle, GWL_STYLE) or $0008 {PBS_MARQUEE});
  SendMessage(ProgressBar.Handle, WM_USER + 10 {PBM_SETMARQUEE}, Ord(Value), 35);
  {$ENDIF}
  ProgressTimer.Enabled := Value;
end;

procedure TMainWindow.AddFolderButtonClick(Sender: TObject);
var
  I: Integer;
  Path: string;
  {$IFDEF FPC}
  Dialog: TSelectDirectoryDialog;
  {$ENDIF}
begin
  {$IFDEF FPC}
  { Keep the Lazarus-only dialog out of the form designer's component list. }
  Dialog := TSelectDirectoryDialog.Create(Self);
  try
    Dialog.Title := PhotoText('Выберите папку с фотографиями');
    if not Dialog.Execute then Exit;
    Path := Dialog.FileName;
  finally
    Dialog.Free;
  end;
  {$ELSE}
  Path := '';
  if not SelectDirectory(PhotoText('Выберите папку с фотографиями'), '', Path) then Exit;
  {$ENDIF}
  Path := ExpandFileName(Path);
  for I := 0 to FolderList.Items.Count - 1 do
    if NormalizedPath(FolderList.Items[I]) = NormalizedPath(Path) then Exit;
  FolderList.Items.Add(Path);
  Status(PhotoText('Список папок изменён. Индекс обновится после нажатия «Проиндексировать фото».'));
end;

procedure TMainWindow.RemoveFolderButtonClick(Sender: TObject);
begin
  if FolderList.ItemIndex >= 0 then FolderList.Items.Delete(FolderList.ItemIndex);
  Status(PhotoText('Список папок изменён. Индекс обновится после нажатия «Проиндексировать фото».'));
end;

procedure TMainWindow.StoreConfiguration(AutoEnabled: Boolean);
var Settings: TAppSettings; State: TAppState; Lock: TAppMutex;
begin
  Lock := TAppMutex.Create('update', 10000);
  try
    if not Lock.Acquired then raise Exception.Create(PhotoText('Сейчас выполняется смена обоев. Повторите сохранение.'));
    Settings := TAppSettings.Create;
    try
      Settings.Folders.Assign(FolderList.Items);
      Settings.Mode := TChangeMode(ModeCombo.ItemIndex);
      Settings.RandomFromAll := RandomFromAllCheck.Checked;
      Settings.AutoEnabled := AutoEnabled;
      if AutoEnabled then State := LoadState else State := EmptyState;
      { Snapshot and rollback include old installations, not only this EXE. }
      SaveScheduledSettings(Settings, State);
      FAutoEnabled := AutoEnabled;
    finally
      Settings.Free;
    end;
  finally Lock.Free; end;
end;

procedure TMainWindow.EnableAutoButtonClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    try
      StoreConfiguration(True);
      RefreshAutoStatus;
      Status(PhotoText('Задания Планировщика и автоматическая смена включены. Окно можно закрыть.'));
    except
      on E: Exception do
      begin
        RefreshAutoStatus;
        Status(PhotoText('Не удалось добавить задания в Планировщик: ') + E.Message);
        LogMessage(StatusMemo.Text);
        MessageDlg(StatusMemo.Text, mtError, [mbOK], 0);
      end;
    end;
  finally Screen.Cursor := crDefault; end;
end;

procedure TMainWindow.DisableAutoButtonClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    try
      { Hold the same lock as the wallpaper engine through task removal and
        saving AutoEnabled=False. Already queued --auto runs then do nothing. }
      StoreConfiguration(False);
      RefreshAutoStatus;
      DisableAutoButton.Enabled := False;
      LogMessage(PhotoText('Задания Планировщика удалены, автоматическая смена отключена. Завершение приложения.'));
      Close;
    except
      on E: Exception do
      begin
        RefreshAutoStatus;
        Status(PhotoText('Не удалось отключить задания Планировщика; приложение осталось открытым: ') + E.Message);
        LogMessage(StatusMemo.Text);
        MessageDlg(StatusMemo.Text, mtError, [mbOK], 0);
      end;
    end;
  finally Screen.Cursor := crDefault; end;
end;

procedure TMainWindow.SaveButtonClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    try
      StoreConfiguration(FAutoEnabled);
      RefreshAutoStatus;
      if FAutoEnabled then Status(PhotoText('Настройки сохранены. Задания Windows: ') + ScheduleTaskPrefix + '-Session / -Check')
      else Status(PhotoText('Настройки сохранены. Автоматическая смена отключена.'));
    except
      on E: Exception do
      begin
        Status(PhotoText('Не удалось сохранить настройки: ') + E.Message);
        LogMessage(StatusMemo.Text);
        MessageDlg(StatusMemo.Text, mtError, [mbOK], 0);
      end;
    end;
  finally Screen.Cursor := crDefault; end;
end;

procedure TMainWindow.IndexButtonClick(Sender: TObject);
begin
  if FolderList.Items.Count = 0 then
  begin
    MessageDlg(PhotoText('Добавьте хотя бы одну папку с фотографиями.'), mtInformation, [mbOK], 0);
    Exit;
  end;
  try
    StoreConfiguration(FAutoEnabled);
    FIndexLock := TAppMutex.Create('index');
    if not FIndexLock.Acquired then
    begin
      FreeAndNil(FIndexLock);
      raise Exception.Create(PhotoText('Индексация уже запущена в другой копии приложения.'));
    end;
    FWorker := TIndexThread.Create(FolderList.Items, AppFile(IndexName));
    SetBusy(True);
    Status(PhotoText('Идёт индексация. Старый индекс остаётся доступен до завершения.'));
    FWorker.StartScanning;
  except
    on E: Exception do
    begin
      FreeAndNil(FWorker);
      FreeAndNil(FIndexLock);
      SetBusy(False);
      Status(PhotoText('Не удалось начать индексацию: ') + E.Message);
      LogMessage(StatusMemo.Text);
    end;
  end;
end;

procedure TMainWindow.CancelIndexButtonClick(Sender: TObject);
begin
  if FWorker <> nil then
  begin
    FWorker.Cancel;
    CancelIndexButton.Enabled := False;
    Status(PhotoText('Останавливаю индексацию. Предыдущий индекс будет сохранён.'));
  end;
end;

procedure TMainWindow.ProgressTimerTimer(Sender: TObject);
var P: TIndexProgress;
begin
  if FWorker = nil then Exit;
  P := FWorker.Progress;
  CurrentFolderEdit.Text := P.CurrentFolder;
  ProgressLabel.Caption := Format(PhotoText('Обработано файлов: %d   В индекс: %d   Из них без даты: %d   Ошибок: %d'),
    [P.Processed, P.Indexed, P.WithoutDate, P.Errors]);
  if not P.Done then Exit;
  FWorker.WaitFor;
  if P.Cancelled then
  begin
    Status(PhotoText('Индексация остановлена. Предыдущий индекс сохранён.') + sLineBreak + P.ErrorMessage);
  end
  else
  begin
    FreeAndNil(FIndex);
    FIndex := FWorker.TakeIndex;
    RefreshIndex;
    Status(Format(PhotoText('Готово. Обработано: %d. Добавлено: %d. Из них без даты: %d. Ошибок: %d.'),
      [P.Processed, P.Indexed, P.WithoutDate, P.Errors]));
    if P.Errors > 0 then Status(StatusMemo.Text + sLineBreak + PhotoText('Последняя ошибка: ') + P.ErrorMessage);
  end;
  LogMessage(StatusMemo.Text);
  FreeAndNil(FWorker);
  FreeAndNil(FIndexLock);
  SetBusy(False);
  if FCloseAfterIndex then Close;
end;

procedure TMainWindow.ChangeButtonClick(Sender: TObject);
var MessageText: string;
begin
  Screen.Cursor := crHourGlass;
  ChangeButton.Enabled := False;
  try
    try
      RunWallpaper(rrManual, MessageText);
      Status(MessageText);
    except
      on E: Exception do
      begin
        Status(PhotoText('Не удалось сменить обои: ') + E.Message);
        LogMessage(StatusMemo.Text);
      end;
    end;
  finally
    ChangeButton.Enabled := FWorker = nil;
    Screen.Cursor := crDefault;
  end;
end;

procedure TMainWindow.LogButtonClick(Sender: TObject);
begin
  ShellExecuteW(Handle, 'open', PWideChar(PhotoWide(AppDirectory)), nil, nil, SW_SHOWNORMAL);
end;

procedure TMainWindow.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := FWorker = nil;
  if not CanClose then
  begin
    FCloseAfterIndex := True;
    CancelIndexButtonClick(nil);
  end;
end;

end.
