# dotfiles-macos

Минималистичная, воспроизводимая настройка macOS (Apple Silicon): `Brewfile`, идемпотентный `bootstrap.sh` и переносимые конфиги `zsh`, `git` и `mise`.

Никаких секретов, токенов, `defaults write` и сторонних шрифтов.

## Быстрый старт на чистой macOS

1. Установите Xcode Command Line Tools (дождитесь завершения в GUI-окне macOS):

   ```bash
   xcode-select --install
   ```

2. Клонируйте репозиторий и запустите установщик:

   ```bash
   git clone https://github.com/pxnomar/dotfiles-macos.git ~/.dotfiles
   ~/.dotfiles/bootstrap.sh
   ```

## Флаги `bootstrap.sh`

Без флагов выполняются все три шага подряд. Можно запускать выборочно или комбинировать:

```bash
~/.dotfiles/bootstrap.sh --brew      # Xcode CLT check, Homebrew, brew bundle
~/.dotfiles/bootstrap.sh --links     # Симлинки конфигов (с бэкапом *.bak.<ts>)
~/.dotfiles/bootstrap.sh --runtimes  # mise install + uv Python 3.14 + markitdown[all]
~/.dotfiles/bootstrap.sh --help      # Справка
```

> На шаге `--brew` скрипт один раз запрашивает `sudo` для `.pkg`-касков (`openvpn-connect`, `windows-app`).

## Симлинки

| Файл в репозитории | Целевой путь |
|---|---|
| `zsh/zshenv` | `~/.zshenv` |
| `zsh/zprofile` | `~/.zprofile` |
| `zsh/zshrc` | `~/.zshrc` |
| `git/gitconfig` | `~/.gitconfig` |
| `mise/config.toml` | `~/.config/mise/config.toml` |

## Интерактивные алиасы `zsh`

Работают только в интерактивном терминале (скрипты и агенты видят системные бинарники) и полностью совместимы со встроенным `Terminal.app`:

- `ls` → `eza --group-directories-first`
- `ll` → `eza -la --git --group-directories-first`
- `lt` → `eza --tree --level=2 --git-ignore`
- `cat` → `bat --paging=never --theme=ansi --style=plain`
- `tw` → `typst watch`, `tc` → `typst compile`, `md` → `markitdown`
- `find` и `grep` **не переопределены** — используйте `fd` и `rg` напрямую.

Временный откат к системной утилите: `\ls`, `\cat` (или `command ls`, `command cat`).

## После установки (вручную)

1. Перезапустите шелл: `exec zsh`
2. Авторизуйтесь в GitHub CLI: `gh auth login`
3. Проверьте окружение: `git config --list`, `mise ls`, `uv python list`, `markitdown --help`
4. Настройте схему `Terminal.app`, системные параметры macOS и нужные GUI-приложения.
