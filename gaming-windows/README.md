# GameOS — урезанная Windows под Rust и CS2

Набор скриптов, который делает из **официального ISO Windows 10/11** облегчённую игровую сборку
(вырезаны приложения, телеметрия, Copilot/Recall, Xbox, OneDrive, лишние службы), и настраивает
систему под Rust и CS2. Сборка ставится автоматически, оптимизация запускается при первом входе.

> Почему не на базе сторонней сборки (Windows Flash и т.п.)? Её содержимое нельзя проверить:
> в неофициальных сборках часто бывают майнеры, бэкдоры и вырезанные компоненты, из-за которых
> Easy Anti-Cheat (Rust) или VAC/FACEIT (CS2) не запускаются или дают бан за «модифицированную систему».
> Здесь каждое изменение видно в коде, а основа — чистый образ Microsoft.

## Что нужно

- ПК с Windows 10/11, PowerShell от администратора, ~25 ГБ на диске.
- Официальный ISO: https://www.microsoft.com/software-download/windows11
- Windows ADK, компонент **Deployment Tools** (для сборки ISO):
  https://learn.microsoft.com/windows-hardware/get-started/adk-install
- Флешка 8+ ГБ и [Rufus](https://rufus.ie).

## Вариант 1. Собрать свой ISO

```powershell
Set-ExecutionPolicy -Scope Process Bypass
cd C:\путь\к\gaming-windows
.\Build-ISO.ps1 -SourceIso D:\Win11_24H2_Russian_x64.iso
# Edge тоже вырезать:  .\Build-ISO.ps1 -SourceIso D:\Win11.iso -RemoveEdge
```

Получите `GameOS-RustCS2.iso` → Rufus (GPT / UEFI, галочки «настройки установки» снять) → установка.
Вы выбираете только диск; пользователь `Gamer` создастся сам (без пароля), после первого входа
пройдёт оптимизация и ПК перезагрузится.

## Вариант 2. Уже установленная Windows

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\Optimize-Gaming.ps1
```

Скрипт создаёт точку восстановления и бэкап служб. Откат: `Restore-Defaults.ps1` или `rstrui.exe`.

## После установки

1. Драйвер видеокарты с сайта NVIDIA / AMD / Intel (через Центр обновления драйверы GPU не ставятся).
2. Драйвер чипсета, Steam, Rust, CS2.
3. **Ещё раз** запустить `C:\GameOS\Optimize-Gaming.ps1` — он найдёт `RustClient.exe` и `cs2.exe`
   во всех библиотеках Steam и пропишет им профиль.

## Что вырезается

| Категория | Что |
|---|---|
| Приложения | Новости, Погода, Карты, Почта, Teams, Outlook, Clipchamp, OneNote, Office Hub, Solitaire, Xbox-приложения, Feedback Hub, Your Phone, Copilot, Dev Home, Quick Assist, реклама (Candy Crush, TikTok…) |
| Компоненты | IE, WordPad, Steps Recorder, Windows Hello Face, рукописный/речевой ввод, PowerShell ISE, Recall, PowerShell 2.0, SMB1, Work Folders |
| Прочее | OneDrive, телеметрия, реклама в Пуске, веб-поиск, виджеты, Game DVR, BitLocker-автошифрование, резервное хранилище 7 ГБ |
| Службы (откл.) | DiagTrack, WER, диагностика, SysMain, Windows Search, Xbox Live, карты, геолокация, факс, Remote Registry |

**Остаётся** (без этого игры/античиты не работают): Microsoft Store и его зависимости, VC++/UWP-рантаймы,
.NET (3.5 включается сразу), WMI, CryptSvc, брандмауэр, Центр обновления (в ручном режиме),
подпись драйверов, Defender (с исключением папок Steam).

## Что настраивается под Rust / CS2

- Схема питания «Максимальная производительность», без парковки ядер, USB/PCIe-энергосбережения, гибернации.
- Game Mode вкл., HAGS вкл. (нужен для Reflex/Frame Gen), фоновая запись Xbox выкл.
- `RustClient.exe` и `cs2.exe`: высокий приоритет CPU и I/O (IFEO), дискретный GPU, корректный DPI.
- Мышь без «повышенной точности» (сырые 1:1), выключено залипание клавиш по Shift×5.
- Сеть: Nagle выкл. (TcpNoDelay/TcpAckFrequency), энергосбережение сетевой карты выкл.
- Приоритет мультимедиа-планировщика для игр, минимум визуальных эффектов, уведомления выкл.
- Defender не сканирует папки с играми (Rust при загрузке читает десятки ГБ ассетов — это заметно ускоряет вход на сервер).

### Опции (по умолчанию выключены)

```powershell
.\Optimize-Gaming.ps1 -DisableVBS        # выкл. изоляцию ядра: +5–15% FPS на многих CPU
.\Optimize-Gaming.ps1 -DisableDefender   # выкл. Defender в реальном времени (сначала выкл. Tamper Protection)
.\Optimize-Gaming.ps1 -RemoveEdge        # удалить Edge (WebView2 остаётся)
```

## Настройки в самих играх (дают больше, чем любая сборка)

**CS2** — параметры запуска Steam: `-novid -high +fps_max 0`. В игре: NVIDIA Reflex «Вкл. + Boost»,
режим экрана «Полноэкранный», V-Sync выкл.

**Rust** — параметры запуска: `-high -window-mode exclusive`.
Консоль F1: `gc.buffer 4096` (при 16+ ГБ ОЗУ), `graphics.itemskins 0`, `grass.displacement false`.
Самое важное для Rust — 32 ГБ ОЗУ, игра на NVMe SSD и включённый XMP/EXPO в BIOS.

## Важно

- Активация не меняется: ставьте ту редакцию, на которую у вас есть лицензия (по умолчанию Pro;
  для Home: `-Edition Home` и уберите ключ из `autounattend.xml`).
- В `autounattend.xml` язык ru-RU и часовой пояс Москвы — поменяйте при необходимости.
- После крупных обновлений Windows (24H2 → 25H2) часть приложений может вернуться — просто запустите
  `C:\GameOS\Optimize-Gaming.ps1` снова.
