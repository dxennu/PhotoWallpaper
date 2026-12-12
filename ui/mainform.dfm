object MainWindow: TMainWindow
  Left = 200
  Height = 780
  Top = 100
  Width = 1040
  Caption = 'PhotoWallpaper — фотографии этого дня'
  ClientHeight = 780
  ClientWidth = 1040
  Constraints.MinHeight = 740
  Constraints.MinWidth = 1020
  Font.CharSet = RUSSIAN_CHARSET
  Font.Name = 'Segoe UI'
  Font.Height = -13
  OnCloseQuery = FormCloseQuery
  OnCreate = FormCreate
  OnDestroy = FormDestroy
  Position = poScreenCenter
  PixelsPerInch = 96
  TextHeight = 17
  object HeadingLabel: TLabel
    Left = 20
    Height = 28
    Top = 16
    Width = 400
    Caption = 'Фотографии этого дня'
    Font.Name = 'Segoe UI'
    Font.Height = -21
    Font.Style = [fsBold]
    ParentFont = False
  end
  object SubtitleLabel: TLabel
    Left = 20
    Height = 20
    Top = 50
    Width = 840
    Caption = 'JPEG и PNG · с датой и без даты · оригиналы сохраняются без изменений'
  end
  object FolderGroup: TGroupBox
    Left = 16
    Height = 202
    Top = 82
    Width = 650
    Anchors = [akTop, akLeft, akRight]
    Caption = 'Папки с фотографиями — включая все подпапки'
    TabOrder = 0
    object FolderList: TListBox
      Left = 12
      Height = 158
      Top = 26
      Width = 474
      Anchors = [akTop, akLeft, akRight, akBottom]
      ItemHeight = 17
      TabOrder = 0
    end
    object AddFolderButton: TButton
      Left = 498
      Height = 36
      Top = 26
      Width = 138
      Anchors = [akTop, akRight]
      Caption = 'Добавить папку…'
      OnClick = AddFolderButtonClick
      TabOrder = 1
    end
    object RemoveFolderButton: TButton
      Left = 498
      Height = 36
      Top = 72
      Width = 138
      Anchors = [akTop, akRight]
      Caption = 'Убрать из списка'
      OnClick = RemoveFolderButtonClick
      TabOrder = 2
    end
  end
  object IndexGroup: TGroupBox
    Left = 16
    Height = 190
    Top = 294
    Width = 650
    Anchors = [akTop, akLeft, akRight]
    Caption = 'Индексация изображений'
    TabOrder = 1
    object IndexButton: TButton
      Left = 12
      Height = 36
      Top = 26
      Width = 218
      Caption = 'Проиндексировать фото'
      OnClick = IndexButtonClick
      TabOrder = 0
    end
    object CancelIndexButton: TButton
      Left = 242
      Height = 36
      Top = 26
      Width = 104
      Caption = 'Отменить'
      Enabled = False
      OnClick = CancelIndexButtonClick
      TabOrder = 1
    end
    object ProgressBar: TProgressBar
      Left = 360
      Height = 20
      Top = 34
      Width = 276
      Anchors = [akTop, akLeft, akRight]
      TabOrder = 2
      Visible = False
    end
    object CurrentFolderEdit: TEdit
      Left = 12
      Height = 28
      Top = 74
      Width = 624
      Anchors = [akTop, akLeft, akRight]
      ReadOnly = True
      TabOrder = 3
      Text = 'Текущая папка появится здесь во время индексации'
    end
    object ProgressLabel: TLabel
      Left = 12
      Height = 34
      Top = 112
      Width = 624
      Anchors = [akTop, akLeft, akRight]
      AutoSize = False
      Caption = 'Обработано файлов: 0   В индекс: 0   Из них без даты: 0   Ошибок: 0'
      WordWrap = True
    end
    object IndexInfoLabel: TLabel
      Left = 12
      Height = 20
      Top = 154
      Width = 580
      Caption = 'Индекс ещё не создан'
    end
  end
  object ScheduleGroup: TGroupBox
    Left = 16
    Height = 134
    Top = 494
    Width = 650
    Anchors = [akTop, akLeft, akRight]
    Caption = 'Автоматическая смена'
    TabOrder = 2
    object ModeLabel: TLabel
      Left = 12
      Height = 20
      Top = 32
      Width = 54
      Caption = 'Режим:'
    end
    object ModeCombo: TComboBox
      Left = 82
      Height = 28
      Top = 28
      Width = 240
      ItemHeight = 17
      Items.Strings = (
        'Один раз в день'
        'Каждые 3 часа'
      )
      Style = csDropDownList
      TabOrder = 0
    end
    object RandomFromAllCheck: TCheckBox
      Left = 12
      Height = 20
      Top = 64
      Width = 624
      Anchors = [akTop, akLeft, akRight]
      Caption = 'Выбирать случайно фото из всего списка, игнорировать дату'
      Checked = False
      Hint = 'После изменения нажмите «Сохранить настройки».'
      ShowHint = True
      TabOrder = 1
    end
    object EnableAutoButton: TButton
      Left = 12
      Height = 32
      Top = 90
      Width = 306
      Caption = 'Добавить в планировщик'
      OnClick = EnableAutoButtonClick
      TabOrder = 2
    end
    object DisableAutoButton: TButton
      Left = 330
      Height = 32
      Top = 90
      Width = 306
      Anchors = [akTop, akRight]
      Caption = 'Убрать из планировщика и выйти'
      OnClick = DisableAutoButtonClick
      TabOrder = 3
    end
    object SaveButton: TButton
      Left = 448
      Height = 36
      Top = 26
      Width = 188
      Anchors = [akTop, akRight]
      Caption = 'Сохранить настройки'
      OnClick = SaveButtonClick
      TabOrder = 4
    end
  end
  object DatesGroup: TGroupBox
    Left = 682
    Height = 546
    Top = 82
    Width = 342
    Anchors = [akTop, akRight]
    Caption = 'Календарь — 366 дат, включая 29 февраля'
    TabOrder = 3
    object TotalLabel: TLabel
      Left = 12
      Height = 60
      Top = 26
      Width = 314
      AutoSize = False
      Caption = 'В индексе: 0'#13#10'С датой: 0'#13#10'Без даты: 0'
      Font.Style = [fsBold]
      ParentFont = False
    end
    object DatesGrid: TStringGrid
      Left = 12
      Height = 438
      Top = 94
      Width = 318
      Anchors = [akTop, akLeft, akRight, akBottom]
      ColCount = 2
      DefaultColWidth = 138
      DefaultRowHeight = 24
      FixedCols = 0
      Options = [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine, goRowSelect]
      RowCount = 368
      TabOrder = 0
      ColWidths = (
        112
        178
      )
    end
  end
  object ChangeButton: TButton
    Left = 16
    Height = 38
    Top = 640
    Width = 206
    Caption = 'Сменить обои сейчас'
    OnClick = ChangeButtonClick
    TabOrder = 4
  end
  object LogButton: TButton
    Left = 234
    Height = 38
    Top = 640
    Width = 222
    Caption = 'Открыть папку приложения'
    OnClick = LogButtonClick
    TabOrder = 5
  end
  object StatusMemo: TMemo
    Left = 16
    Height = 78
    Top = 688
    Width = 1008
    Anchors = [akTop, akLeft, akRight, akBottom]
    ReadOnly = True
    ScrollBars = ssVertical
    TabOrder = 6
  end
  object ProgressTimer: TTimer
    Enabled = False
    Interval = 200
    OnTimer = ProgressTimerTimer
    left = 976
    top = 24
  end
end
