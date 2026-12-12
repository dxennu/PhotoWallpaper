unit PhotoEngine;

{$I photocompiler.inc}

interface

uses PhotoCompat, SysUtils, PhotoCore;

function RunWallpaper(Reason: TRunReason; out MessageText: string): Boolean;

implementation

uses DateUtils, PhotoStorage, PhotoPlatform, PhotoRender, PhotoScheduler;

function RunWallpaper(Reason: TRunReason; out MessageText: string): Boolean;
var Lock: TAppMutex; Settings: TAppSettings; State: TAppState;
  Index: TPhotoIndex; Candidates: TIntegerArray; D, I, Slot, LastDistance: Integer;
  Photo: TPhoto; Target, LastError: string; LocalNow, UTCNow: TDateTime;
  Rendered: Boolean;
begin
  Result := False;
  MessageText := '';
  Lock := TAppMutex.Create('update');
  try
    if not Lock.Acquired then
    begin
      MessageText := PhotoText('Другая копия приложения уже меняет обои или сохраняет настройки.');
      Exit;
    end;
    Settings := LoadSettings;
    try
      if (Reason <> rrManual) and not Settings.AutoEnabled then Exit;
      State := LoadState;
      LocalNow := Now;
      UTCNow := PhotoLocalToUTC(LocalNow);
      if not ShouldChange(Settings.Mode, Reason, State, LocalNow, UTCNow) then
      begin
        MessageText := PhotoText('Обои уже обновлены; следующая смена пока не требуется.');
        Exit;
      end;
      { A daily no-op exits before the potentially large index is read. }
      Index := LoadIndex(AppFile(IndexName));
      try
        if Index.Count = 0 then
        begin
          MessageText := PhotoText('Индекс пуст. Добавьте папки и проиндексируйте фотографии.');
          LogMessage(MessageText);
          Exit;
        end;
        if not Settings.RandomFromAll and (Index.DatedCount = 0) then
        begin
          MessageText := PhotoText('В индексе только изображения без даты. Включите случайный выбор из всего списка и сохраните настройки.');
          LogMessage(MessageText);
          Exit;
        end;
        Slot := 1 - State.WallpaperSlot;
        Target := AppFile(Format('wallpaper-%d.bmp', [Slot]));
        LastError := '';
        if Settings.RandomFromAll then LastDistance := 0
        else LastDistance := CalendarDays div 2;
        for D := 0 to LastDistance do
        begin
          if Settings.RandomFromAll then Candidates := Index.AllCandidates(State.LastSource)
          else Candidates := Index.CandidatesForDistance(LocalNow, D, State.LastSource);
          for I := 0 to High(Candidates) do
          begin
            Photo := Index.PhotoAt(Candidates[I]);
            if not FileExists(Photo.FileName) then
            begin
              LastError := PhotoText('Файл недоступен: ') + Photo.FileName;
              Continue;
            end;
            Rendered := False;
            try
              RenderWallpaper(Photo, Target);
              Rendered := True;
            except
              on E: Exception do
              begin
                LastError := E.Message;
                LogMessage(PhotoText('Пропуск ') + Photo.FileName + ': ' + E.Message);
              end;
            end;
            if not Rendered then Continue;
            { An OS wallpaper failure is not a broken-photo error: stop immediately. }
            SetDesktopWallpaper(Target);
            State.LastSuccessUTC := PhotoLocalToUTC(Now);
            State.LastLocalDay := LocalDayText(Now);
            State.LastSource := Photo.FileName;
            State.WallpaperSlot := Slot;
            if Reason = rrSession then State.LastSessionUTC := State.LastSuccessUTC;
            SaveState(State);
            MessageText := PhotoText('Установлено: ') + PhotoCaption(Photo) + sLineBreak + Photo.FileName;
            Result := True;
            LogMessage(MessageText);
            if Settings.AutoEnabled and (Settings.Mode = cmThreeHours) then
              try
                RearmTimer(State);
              except
                on E: Exception do
                begin
                  MessageText := MessageText + sLineBreak + PhotoText('Не удалось перенастроить таймер: ') + E.Message;
                  LogMessage(MessageText);
                  { The image WAS set. Do not undo the saved success timestamp. }
                end;
              end;
            Exit;
          end;
        end;
        MessageText := PhotoText('В индексе нет доступных изображений для установки. ') + LastError;
        LogMessage(MessageText);
      finally Index.Free; end;
    finally Settings.Free; end;
  finally Lock.Free; end;
end;

end.
