# Claude Code Multi-Agent Orchestrator

Автоматический пайплайн: **Менеджер → Программист → QA → цикл → Отчёт**
с уведомлениями и интерактивными вопросами через Telegram.

## Как это работает

```
Ты (Telegram)                    Minisforum (сервер)
     │                                │
     ├── описываешь задачу ──────────►│ orchestrator.sh
     │                                │   ├── Менеджер: анализирует задачу
     │◄── вопросы от менеджера ───────│   │
     ├── отвечаешь ──────────────────►│   │
     │                                │   ├── Менеджер: формирует ТЗ
     │◄── "ТЗ готово, передаю" ──────│   │
     │                                │   ├── Программист: пишет код
     │◄── "QA проверяет" ────────────│   │
     │                                │   ├── QA: проверяет
     │◄── "найдены замечания" ───────│   │   ├── замечания → программист
     │                                │   │   └── цикл до одобрения
     │◄── "QA одобрил!" ─────────────│   │
     │                                │   └── Менеджер: формирует отчёт
     │◄── отчёт ─────────────────────│
     │                                │
```

## Установка на сервер (Proxmox LXC/VM)

### 1. Подготовка системы

```bash
sudo apt update && sudo apt install -y jq curl tmux git
```

### 2. Установка Claude Code

```bash
curl -fsSL https://claude.ai/install.sh | bash
source ~/.bashrc
```

### 3. Аутентификация (с локальной машины)

```bash
# На компьютере с браузером:
claude setup-token
# Скопируй токен

# На сервере:
echo 'export CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat01-...' >> ~/.bashrc
source ~/.bashrc
```

### 4. Настройка оркестратора

```bash
chmod +x setup.sh orchestrator.sh
./setup.sh
```

Скрипт проведёт через:
- Создание Telegram-бота
- Проверку Claude Code
- Установку зависимостей
- Сохранение конфигурации

## Использование

### Быстрый запуск

```bash
source ~/.claude-orchestrator/config.env
./orchestrator.sh ~/projects/myapp "Добавить валидацию email в форму регистрации"
```

### Запуск в фоне (рекомендуется)

```bash
# Запустить в tmux-сессии
tmux new -s task -d './orchestrator.sh ~/projects/myapp "описание задачи"'

# Проверить статус
tmux attach -t task

# Отсоединиться: Ctrl+B, потом D
```

### Удобный alias

Добавь в `~/.bashrc`:

```bash
task() {
    local dir="${1:-.}"
    local desc="$2"
    source ~/.claude-orchestrator/config.env
    tmux new -s "task_$(date +%H%M)" -d \
        "$HOME/orchestrator.sh '$dir' '$desc'"
    echo "Задача запущена. Уведомления придут в Telegram."
    echo "tmux attach -t task_$(date +%H%M)  — подключиться к сессии"
}
```

Потом просто:

```bash
task ~/projects/myapp "Исправить баг с датами в UTC"
```

## Структура файлов

```
~/.claude-orchestrator/
├── config.env          # токены и настройки
├── logs/               # логи каждой задачи
│   └── task_20260405_143022.log
└── reports/            # отчёты менеджера
    └── report_20260405_143022.md
```

## Настройка

Переменные окружения в `config.env`:

| Переменная          | Описание                        | По умолчанию |
|--------------------|---------------------------------|--------------|
| TELEGRAM_BOT_TOKEN | Токен бота от @BotFather        | обязательно  |
| TELEGRAM_CHAT_ID   | ID твоего чата                  | обязательно  |
| MAX_QA_ITERATIONS  | Макс. циклов QA                 | 5            |

## Советы

- **Первый запуск** — дай простую задачу для проверки пайплайна
- **Логи** — если что-то пошло не так, смотри `~/.claude-orchestrator/logs/`
- **Телефон** — поставь Telegram на телефон, чтобы отвечать на вопросы менеджера откуда угодно
- **tmux** — всегда запускай через tmux, иначе задача умрёт при обрыве SSH
