# `SPEC.md` — Спецификация `dotfiles-macos`

## 1. Цель и границы
- **Репозиторий:** публичный GitHub `https://github.com/pxnomar/dotfiles-macos`, клонируется в `~/.dotfiles`.
- **Политика секретов:** строго **0 секретов** в репе (никаких ключей, токенов, `.ovpn`, подписок, `.env`, истории шелла). Локальный `AUDIT.md` хранится вне репозитория и добавлен в `.gitignore`.
- **Область ответственности:** сырой сборщик пакетов (`Brewfile`), идемпотентный `bootstrap.sh`, настройки macOS (`macos/settings.sh`), конфиги `zsh`, `git` и `mise`.
- **Вне скоупа (настраивается вручную после переустановки):** схема `Terminal.app` (`Clear Dark`), тонкие настройки GUI-приложений, сторонние шрифты (`font-*`, Nerd Fonts, `Manrope`), AI-конфиги, прочие разделы macOS System Settings и старые хвосты в `~`.

## 2. Структура репозитория (`~/.dotfiles`)
```text
dotfiles-macos/
├── .gitignore
├── README.md            # Инструкция запуска на голой macOS и шпаргалка флагов
├── SPEC.md              # Зафиксированное ТЗ
├── Brewfile.base        # Этап 1 (до VPN): clash-verge-rev + obsidian
├── Brewfile             # Этап 2: 12 CLI formulae + 23 GUI casks (0 taps)
├── bootstrap.sh         # Идемпотентный установщик (--base | --brew | --links | --runtimes | --ide | --dsh | --macos)
├── dsh/
│   └── plugins.txt      # 9 активных плагинов DeepSeek Harness Desktop (без пина версий)
├── git/
│   └── gitconfig        # -> ~/.gitconfig
├── ide/
│   └── extensions.txt   # 18 расширений Antigravity IDE
├── macos/
│   └── settings.sh      # Автонастройка macOS (Дисплеи, Аккумулятор, Обновления, Оформление, Dock, Меню, Spotlight, Экран, Клавиатура, Трекпад)
├── mise/
│   └── config.toml      # -> ~/.config/mise/config.toml
└── zsh/
    ├── zshenv           # -> ~/.zshenv
    ├── zprofile         # -> ~/.zprofile
    └── zshrc            # -> ~/.zshrc
```

## 3. Состав `Brewfile.base` и `Brewfile`
- **`Brewfile.base` (`2` casks, ставятся до VPN через `--base`):**
  `clash-verge-rev`, `obsidian` (только `.app`-бандлы; `sudo` нужен лишь если сам Homebrew ещё не установлен).
- **`Brewfile` — CLI formulae (`12` шт., все из `homebrew/core`):**
  `bat`, `biome`, `eza`, `fd`, `gh`, `jq`, `mise`, `ouch`, `ripgrep`, `ruff`, `typst`, `uv`.
- **`Brewfile` — GUI casks (`23` шт., все из `homebrew/cask`, `0` дополнительных taps; итого `25` вместе с `Brewfile.base`):**
  `antigravity`, `antigravity-cli`, `antigravity-ide`, `artcraft-launcher`, `bruno`, `dbeaver-community`, `deepseek-harness`, `drawio`, `figma`, `google-chrome`, `handy`, `jetbrains-toolbox`, `keka`, `obs`, `onlyoffice`, `openmtp`, `openvpn-connect`, `orbstack`, `pearcleaner`, `sonarqube-cli`, `utm`, `windows-app`, `yandex-music`.
  - `.pkg`-установщики (требуют `sudo` на шаге `--brew`): `openvpn-connect`, `windows-app`.
- **Осознанно не переносится:** `telegram` (ставится из App Store), `libreoffice`, `android-file-transfer`, `Android Studio`, `Riot Client`, `rustup`/`cargo`, `go`, `java`, `php`, Python `3.12`/`3.13`, `Manrope` и Nerd Fonts, `fzf`/`zoxide`/`git-delta`/`dust`/`procs`, `stow`/`chezmoi`.

## 4. Рантаймы и конфиги
- **`mise` (`mise/config.toml` → `~/.config/mise/config.toml`):**
  - `[tools]`: `node = "lts"` (вместе с `npm`), `pnpm = "latest"`.
  - `[settings]`: `idiomatic_version_file_enable_tools = ["node", "pnpm"]`.
- **`uv` (в шаге `--runtimes`):**
  - `uv python install 3.14` (единственная версия по умолчанию).
  - `uv tool install --upgrade --python 3.14 'markitdown[all]'` (подтверждена совместимость prebuilt wheels на `arm64 macOS 27.2.1`: `markitdown==0.1.10`, `magika==1.0.3`, `onnxruntime==1.32.0`).
- **`git` (`git/gitconfig` → `~/.gitconfig`):**
  - `[user]`: `name = pxnomar`, `email = pxnomar@gmail.com`.
  - `[init]`: `defaultBranch = main`.
  - `[http]`: `version = HTTP/1.1`, `postBuffer = 524288000` (500 MiB, защита от обрывов HTTP/2).
  - `[credential "https://github.com"]` и `[credential "https://gist.github.com"]`: `helper =` + `helper = !/opt/homebrew/bin/gh auth git-credential`.

### 4.1 DeepSeek Harness Desktop (`dsh/plugins.txt` + `--dsh`)
- **Единый источник истины:** только `cask "deepseek-harness"` и его встроенный CLI (`/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh`, собственный Node 24 / pnpm 11). Отдельный Node-пакет `dsh` не ставится.
- **Состав (`9` активных плагинов без фиксации версий):** `@liustack/modlens`, `billion-context`, `brooks-lint`, `cc-safety-net`, `dsh-context`, `dsh-free-search`, `dsh-mnemon`, `dshmarket`, `github:GanyuanRan/Aegis`.
- **Исключено:** `dsh-design-studio` (был отключён) и `cordis.patch.yml` (настраивается вручную в GUI, чтобы избежать конфликтов перезаписи и версий).
- **Механика `--dsh`:** проверяет наличие `.app`, инициализированный `~/.dsh/profiles/desktop/package.json` и отсутствие запущенного процесса `DeepSeek Harness` (`pgrep`). При полном запуске без флагов и неготовности профиля аккуратно пропускает шаг с подсказкой. Пробует быстрый батч-инсталл; при ошибке отката переключается на поштучную установку со списком проблемных пакетов.

### 4.2 Antigravity IDE (`ide/extensions.txt` + `--ide`) и Antigravity App
- **Antigravity IDE:** 18 расширений в `ide/extensions.txt` устанавливаются через `antigravity-ide --install-extension` на шаге `--ide` (входит в дефолтный прогон `bootstrap.sh`). Добавлен `biomejs.biome`, убраны дубль `ms-azuretools.vscode-docker` и тормозящий `wix.vscode-import-cost`. `settings.json` настраивается вручную в GUI.
- **Antigravity App / CLI:** 7 Marketplace-плагинов (`chrome-devtools-plugin`, `context7`, `figma`, `gemini-api`, `gsheets`, `modern-web-guidance-plugin`, `wordpress`) зафиксированы шпаргалкой в `README.md` (ставятся вручную в Plugins Manager, т.к. часть требует OAuth).

### 4.3 Настройки macOS (`macos/settings.sh` + `--macos`)
- **Порядок выполнения:** закрывает `System Settings` (чтобы кэш UI не перезаписал ключи), применяет настройки (включая единый вызов `swift` для `DisplayServices`, `CoreBrightness`, `PowerUI`, `SkyLight` и проверки браузера), перезапускает `Dock`, `Finder`, `SystemUIServer`, `ControlCenter` и `Spotlight`.
- **Дисплеи (`DisplayServices` + `CoreBrightness`):** выключает автояркость на встроенном дисплее (`DisplayServicesEnableAmbientLightCompensation(id, false)`) и включает Night Shift 24/7 (`CBBlueLightClient`: расписание `00:00–23:59`, `mode = 2`, максимальная теплота `1.0`, `enabled = true`).
- **Аккумулятор (`PowerUISmartChargeClient` + `pmset` + `/Library/Preferences/.GlobalPreferences`):** лимит зарядки `90%` (`mclEnabled = 1`), оптимизированная зарядка (`optimizedCharging = 1`), `lowpowermode = 0`, `lessbright = 0`, `sleep = 0` от сети, `womp = 0` от батареи / `1` от сети, `com.apple.coremedia.optimizeVideoStreamingOnBattery = true`. `sudo` запрашивается только при отличии системных значений от целевых.
- **Основные → Обновление ПО (`/Library/Preferences/com.apple.SoftwareUpdate`):** `AutomaticDownload = false`, `AutomaticallyInstallMacOSUpdates = false`, `ConfigDataInstall = true`, `CriticalUpdateInstall = true`.
- **Оформление (`NSGlobalDomain`):** `AppleInterfaceStyle = Dark`, `NSGlassTintAmount = 1` (+ `NSGlassBuddyTintAmount`, `NSGlassEverEditedInBuddy`), `AppleAccentColor = 1` (оранжевый), автоцвет выделения (`AppleHighlightColor` удаляется), `NSTableViewDefaultSizeMode = 3` (большие значки), `AppleReduceDesktopTinting = false`.
- **Рабочий стол и Dock (`com.apple.dock`, `com.apple.WindowManager`, `com.apple.widgets`, `com.apple.spaces`, `NSGlobalDomain`):** Dock (`tilesize = 55`, `magnification = false`, `orientation = bottom`, `mineffect = scale`, `minimize-to-application = true`, `show-recents = false`), Stage Manager (`AppWindowGroupingBehavior = 1` как `int`), виджеты (`com.apple.widgets widgetAppearance = 0` — «Всегда»), `EnableTiledWindowMargins = false`, Mission Control и `spans-displays = false`, все 4 активных угла в `1` (выключены).
- **Строка меню (`SkyLight` + `com.apple.controlcenter` / `ByHost` + `com.apple.TextInputMenu` + `ByHost/com.apple.Spotlight`):** фон строки меню выключен (`SLSSetMenuBarUseBlurredAppearance(false, true)`), `AutoHideMenuBarOption = 2`, `_HIHideMenuBar = false`, `AppleMenuBarVisibleInFullscreen = false`, `NumberOfRecents = 0`, `ShowSuggestions = true`, `RemoteLiveActivitiesEnabled = true`, все 15 модулей строки меню (`2` / `8`), `userMenuExtraStyle = 2`, `TextInputMenu visible = true`, `MenuItemHidden = true` для Spotlight.
- **Spotlight (`com.apple.Spotlight` + `com.apple.assistant.support`):** `Search Queries Data Sharing Status = 2`, `PasteboardHistoryEnabled = true`, `SPPasteboardFTEEngaged = true`, точные массивы `EnabledPreferenceRules` (8 элементов) и `DisabledUTTypes` (14 элементов).
- **Экран блокировки (`pmset`, `com.apple.screensaver`, `com.apple.controlcenter`, `/Library/Preferences/com.apple.loginwindow`):** `displaysleep = 10` (батарея и сеть), `askForPassword = 1`, `askForPasswordDelay = 0`, `ShowLiveActivitiesAtLockScreen = true`, `HideUserAvatarAndName = false`, `RetriesUntilHint = 0`, `LoginwindowText` удалён, `SHOWFULLNAME = false`, `PowerOffDisabled = false`.
- **Клавиатура (`NSGlobalDomain`, `com.apple.HIToolbox`, `KeyboardBrightnessClient`, Carbon `TIS`):** `KeyRepeat = 2`, `InitialKeyRepeat = 15`, `AppleKeyboardUIMode = 2`, `AppleFnUsageType = 1`, Диктовка выкл, автояркость подсветки вкл + `idleDimTime = 0.0`, источники ввода: включены `Russian` и `ABC`, `US` отключён.
- **Трекпад (`AppleMultitouchTrackpad`, `AppleBluetoothMultitouch.trackpad`, `NSGlobalDomain`, `ByHost`, `com.apple.dock`):** точная синхронизация всех 3 вкладок трекпада (`scaling = 0.875`, лёгкий клик, Force Click вкл, естественная прокрутка выкл, жесты 2/3 пальцами, `showAppExposeGestureEnabled`, `showLaunchpadGestureEnabled`, `showDesktopGestureEnabled`).
- **Закреплённые приложения в Dock (`persistent-apps` / `persistent-others`):** выполняется последним перед `activateSettings -u` и перезапуском `Dock`; оставляет только `Finder` (встроенный слева) + `Clash Verge`, `Antigravity`, `DeepSeek Harness`, `Antigravity IDE`, `Google Chrome` (пропуская неустановленные).
- **Браузер по умолчанию:** если `Google Chrome` установлен и ещё не обработчик `https`, вызывает `LSSetDefaultHandlerForURLScheme` для `http` и `https` (macOS покажет одно окно подтверждения).
- **Read-back проверка:** скрипт проверяет состояние автояркости, Night Shift, `PowerUI` (`chargeLimit`, `mclEnabled`, `optimizedCharging`), `SLSGetMenuBarUseBlurredAppearance`, `pmset -g custom`, массивы Spotlight (через `defaults export | python3`) и все записанные/удалённые ключи `defaults` (включая `-currentHost`).

## 5. Политика `zsh` (целевой холодный старт `< 60 ms`)
- **Движок:** голый `zsh` без фреймворков и сторонних плагинов, 100% совместимость со встроенным `Terminal.app` (без TrueColor и без Nerd Fonts).
- **`zsh/zshenv`:** `SHELL_SESSIONS_DISABLE=1`, `typeset -U path PATH`, базовый `PATH` (`$HOME/.local/bin`, `/opt/homebrew/bin`, `/opt/homebrew/sbin`).
- **`zsh/zprofile`:** Homebrew `shellenv zsh`, `mise activate zsh --shims`, JetBrains Toolbox scripts `PATH` (если есть), `~/.orbstack/shell/init.zsh` (если есть). Вычищен `ANDROID_HOME`.
- **`zsh/zshrc`:**
  - `typeset -U path PATH fpath FPATH`, приоритет `$HOME/.local/bin`, Homebrew `site-functions` в `fpath`, `mise activate zsh`.
  - Вычищены мёртвые `$HOME/.cargo/bin`, `$HOME/go/bin`, функция `wp()`, `fnm`, `vpn-setup`/`vpn-off`.
  - `export PIP_REQUIRE_VIRTUALENV=true`.
  - История (`HISTSIZE=50000`, `SAVEHIST=50000`, `share_history`, `hist_ignore_all_dups`, `hist_ignore_space`, `hist_reduce_blanks`, `extended_history`).
  - **Умный `compinit`:** пересобирает `~/.zcompdump` только если файла нет или он старше 24 часов, иначе `compinit -C`.
  - **Нативный Git-prompt (`vcs_info`):** стандартные ANSI-цвета (`%F{cyan}%1~%f${vcs_info_msg_0_} %# `).
  - **Интерактивные алиасы** (только при `[[ -o interactive ]]` + `command -v`):
    - `ls='eza --group-directories-first'`
    - `ll='eza -la --git --group-directories-first'`
    - `lt='eza --tree --level=2 --git-ignore'`
    - `cat='bat --paging=never --theme=ansi --style=plain'`
    - `tw='typst watch'`, `tc='typst compile'`, `md='markitdown'`
    - `find` и `grep` **не переопределяются** (`fd` и `rg` вызываются своими именами).
    - Быстрый откат к системным утилитам: `\ls`, `\cat` (или `command ls`, `command cat`).

## 6. Логика `bootstrap.sh`
- `set -euo pipefail`, проверка macOS (`Darwin`) и Apple Silicon (`/opt/homebrew`).
- Флаги: без флагов запускает все 6 шагов подряд (`--dsh` пропускается с подсказкой, если профиль Desktop не инициализирован); поддерживает `--base`, `--brew`, `--links`, `--runtimes`, `--ide`, `--dsh`, `--macos`, `-h|--help` (можно комбинировать).
- **`--macos`:** запускает `macos/settings.sh` и напоминает про выход из учётки/перезагрузку для глобальных параметров оформления.
- **`warm_sudo()`:** общий переиспользуемый хелпер прогрева `sudo -v` с фоновым keep-alive и очисткой через `trap` (не запускает дублирующий keep-alive).
- **`--base` (Этап 1, до VPN):** заранее линкует `git/gitconfig` в `~/.gitconfig` (чтобы HTTP/1.1 и буфер 500 МБ подхватили и установщик Homebrew, и сам `brew`, который чистит `GIT_CONFIG_*` через `env -i`), создаёт временный `HOMEBREW_CURLRC` с `http1.1`, проверяет Xcode CLT, при отсутствии Homebrew запрашивает `sudo` через `warm_sudo()` и ставит Homebrew (скачивая `install.sh` через `curl --http1.1` циклом из 3 попыток, с `GIT_CONFIG_*`, `HOMEBREW_CURL_RETRIES=5`, `NONINTERACTIVE=1`), устанавливает `Brewfile.base` (`clash-verge-rev` и `obsidian`) с `HOMEBREW_CURLRC`, `HOMEBREW_CURL_RETRIES=5` и `brew bundle --verbose` (живой прогресс-бар `curl`) и выводит напоминание включить **TUN Mode** в Clash Verge перед полной установкой.
- **`--brew` (Этап 2):** проверяет Xcode CLT, ставит Homebrew если отсутствует (через `warm_sudo()` + HTTP/1.1), прогревает `sudo` через `warm_sudo()` для `.pkg`-касков, запускает `brew bundle --verbose` с `HOMEBREW_CURL_RETRIES=5` по `Brewfile.base` и `Brewfile`.
- **`--links`:** идемпотентно линкует 5 файлов; если на целевом пути уже корректный симлинк — пропускает; если обычный файл или чужой симлинк — сохраняет резервную копию `*.bak.<YYYYMMDD-HHMMSS>`.
- **`--runtimes`:** подключает Homebrew `shellenv`, запускает `mise install`, `uv python install 3.14` и `uv tool install --upgrade --python 3.14 'markitdown[all]'`.
- **`--ide`:** ставит 18 расширений из `ide/extensions.txt` через `antigravity-ide --install-extension` (при ошибках собирает список проблемных ID и завершается с ненулевым кодом).
- **`--dsh`:** проверяет наличие `DeepSeek Harness.app`, созданного профиля `desktop` и закрытого приложения, затем ставит 9 плагинов из `dsh/plugins.txt` батчем с откатом на поштучную установку.
- В конце выводит чеклист ручных шагов после установки.

## 7. Фазы миграции
1. **До вайпа:**sanity-чек локальных данных, проверка `markitdown[all]` на Python 3.14 (выполнено), очистка зашитого PAT (выполнено).
2. **Сборка репы:** генерация `dotfiles-macos` (локальный `AUDIT.md` вне репы).
3. **Проверка:** синтаксис (`bash -n`, `zsh -n`), `brew bundle check`, проверка `homebrew/cask` & `homebrew/core`, тест идемпотентности `--links`, изолированный тест `ZDOTDIR`, проверка отсутствия секретов → `gh repo create` + `git push`.
4. **Чистая macOS:** `xcode-select --install` → `git -c http.version=HTTP/1.1 -c http.postBuffer=524288000 clone` в `~/.dotfiles` → `~/.dotfiles/bootstrap.sh --base` → включить **TUN Mode** в Clash Verge → `~/.dotfiles/bootstrap.sh` → `exec zsh` → `gh auth login` → ручная настройка `Terminal.app` и GUI-приложений.
