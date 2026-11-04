unit PhotoEngine;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses SysUtils, PhotoCore;

function RunWallpaper(Reason: TRunReason; out MessageText: string): Boolean;

implementation

uses DateUtils, PhotoStorage, PhotoPlatform, PhotoRender, PhotoScheduler;

function RunWallpaper(Reason: TRunReason; out MessageText: string): Boolean;
var Lock: TAppMutex; Settings: TAppSettings; State: TAppState;
  Index: TPhotoIndex; Candidates: TIntegerArray; D, I, Slot: Integer;
  Photo: TPhoto; Target, LastError: string; LocalNow, UTCNow: TDateTime;
  Rendered: Boolean;
begin
  Result := False;
  MessageText := '';
  Lock := TAppMutex.Create('update');
  try
    if not Lock.Acquired then
    begin
      MessageText := UTF8String('Другая копия приложения уже меняет обои или сохраняет настройки.');
      Exit;
    end;
    Settings := LoadSettings;
    try
      if (Reason <> rrManual) and not Settings.AutoEnabled then Exit;
      State := LoadState;
      LocalNow := Now;
      UTCNow := LocalTimeToUniversal(LocalNow);
      if not ShouldChange(Settings.Mode, Reason, State, LocalNow, UTCNow) then
      begin
        MessageText := UTF8String('Обои уже обновлены; следующая смена пока не требуется.');
        Exit;
      end;
      { A daily no-op exits before the potentially large index is read. }
      Index := LoadIndex(AppFile(IndexName));
      try
        if Index.Count = 0 then
        begin
          MessageText := UTF8String('Индекс пуст. Добавьте папки и проиндексируйте фотографии.');
          LogMessage(MessageText);
          Exit;
        end;
        Slot := 1 - State.WallpaperSlot;
        Target := AppFile(Format('wallpaper-%d.jpg', [Slot]));
        LastError := '';
        for D := 0 to CalendarDays div 2 do
        begin
          Candidates := Index.CandidatesForDistance(LocalNow, D, State.LastSource);
          for I := 0 to High(Candidates) do
          begin
            Photo := Index.PhotoAt(Candidates[I]);
            if not FileExists(Photo.FileName) then
            begin
              LastError := UTF8String('Файл недоступен: ') + Photo.FileName;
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
                LogMessage(UTF8String('Пропуск ') + Photo.FileName + ': ' + E.Message);
              end;
            end;
            if not Rendered then Continue;
            { An OS wallpaper failure is not a broken-photo error: stop immediately. }
            SetDesktopWallpaper(Target);
            State.LastSuccessUTC := LocalTimeToUniversal(Now);
            State.LastLocalDay := LocalDayText(Now);
            State.LastSource := Photo.FileName;
            State.WallpaperSlot := Slot;
            if Reason = rrSession then State.LastSessionUTC := State.LastSuccessUTC;
            SaveState(State);
            MessageText := UTF8String('Установлено: ') + PhotoCaption(Photo) + LineEnding + Photo.FileName;
            Result := True;
            LogMessage(MessageText);
            if Settings.AutoEnabled and (Settings.Mode = cmThreeHours) then
              try
                RearmTimer(State);
              except
                on E: Exception do
                begin
                  MessageText := MessageText + LineEnding + UTF8String('Не удалось перенастроить таймер: ') + E.Message;
                  LogMessage(MessageText);
                  { The image WAS set. Do not undo the saved success timestamp. }
                end;
              end;
            Exit;
          end;
        end;
        MessageText := UTF8String('В индексе нет доступных JPEG для установки. ') + LastError;
        LogMessage(MessageText);
      finally Index.Free; end;
    finally Settings.Free; end;
  finally Lock.Free; end;
end;

end.
