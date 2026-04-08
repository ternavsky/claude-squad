#!/bin/bash
# ============================================================================
# Telegram-слушатель для Claude Code Multi-Agent Orchestrator
# Работает как демон — принимает задачи из Telegram и запускает оркестратор
# ============================================================================

TELEGRAM_BOT_TOKEN="${TELEGRAM_BOT_TOKEN:?Установи TELEGRAM_BOT_TOKEN}"
TELEGRAM_CHAT_ID="${TELEGRAM_CHAT_ID:?Установи TELEGRAM_CHAT_ID}"
ORCHESTRATOR="$HOME/orchestrator.sh"
DEFAULT_PROJECT_DIR="$HOME/projects"
PIDFILE="$HOME/.claude-orchestrator/listener.pid"
LOGFILE="$HOME/.claude-orchestrator/logs/listener.log"

mkdir -p "$HOME/.claude-orchestrator/logs" "$DEFAULT_PROJECT_DIR"

PENDING_TASK=""
PENDING_STATE=""

# ── Telegram-функции ──────────────────────────────────────────────────────────

tg_send() {
    local message="$1"
    if [ ${#message} -gt 4000 ]; then
        message="${message:0:3997}..."
    fi
    curl -s -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
        -d chat_id="$TELEGRAM_CHAT_ID" \
        --data-urlencode "text=$message" \
        > /dev/null 2>&1
}

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOGFILE"
}

start_task() {
    local project_dir="$1"
    local description="$2"

    log "Новая задача: $description (проект: $project_dir)"
    tg_send "🚀 Запускаю задачу...
📂 Проект: $project_dir"

    tmux new-session -d -s orchestrator \
        "source $HOME/.claude-orchestrator/config.env && $ORCHESTRATOR '$project_dir' '$description'; echo 'Задача завершена. Нажми Enter.'; read"

    PENDING_TASK=""
    PENDING_STATE=""
}

# ── Обработка команд ─────────────────────────────────────────────────────────

handle_message() {
    local text="$1"

    # /start или /help
    if echo "$text" | grep -qi "^/start\|^/help"; then
        tg_send "🤖 Claude Orchestrator

Команды:

/task <описание> — новая задача (спросит проект)
/task <путь> :: <описание> — задача для конкретного проекта
/status — текущий статус
/projects — список проектов
/logs — последние логи
/stop — остановить текущую задачу
/newproject <имя> — создать проект

Примеры:
/task Напиши REST API для заметок на Express.js
/task ~/projects/myapp :: Добавить авторизацию через JWT"
        return
    fi

    # /task — новая задача
    if echo "$text" | grep -qi "^/task"; then
        local task_text
        task_text=$(echo "$text" | sed 's|^/task\s*||i')

        if [ -z "$task_text" ]; then
            tg_send "Укажи описание задачи:
/task Напиши скрипт для бэкапа базы данных"
            return
        fi

        # Проверяем — не запущена ли уже задача
        if tmux has-session -t orchestrator 2>/dev/null; then
            tg_send "⚠️ Задача уже выполняется. Дождись завершения или отправь /stop"
            return
        fi

        # Парсим путь к проекту (формат: /task путь :: описание)
        local project_dir=""
        local description="$task_text"

        if echo "$task_text" | grep -q "::"; then
            project_dir=$(echo "$task_text" | sed 's/\s*::.*$//' | xargs)
            description=$(echo "$task_text" | sed 's/^.*::\s*//')
            project_dir="${project_dir/#\~/$HOME}"
        fi

        # Если проект указан явно — запускаем
        if [ -n "$project_dir" ]; then
            if [ ! -d "$project_dir" ]; then
                mkdir -p "$project_dir"
            fi
            start_task "$project_dir" "$description"
            return
        fi

        # Проект не указан — спрашиваем
        local projects_list
        projects_list=$(find "$HOME/projects" -maxdepth 1 -mindepth 1 -type d -printf "%f\n" 2>/dev/null | sort)

        if [ -z "$projects_list" ]; then
            tg_send "📂 Нет проектов. Введи имя для нового проекта (латиницей):"
            PENDING_TASK="$description"
            PENDING_STATE="await_new_project"
            return
        fi

        local numbered=""
        local i=1
        while IFS= read -r p; do
            numbered="$numbered
$i. $p"
            i=$((i + 1))
        done <<< "$projects_list"

        tg_send "📂 В каком проекте работать?
$numbered

Отправь номер, имя проекта, или new <имя> для нового."
        PENDING_TASK="$description"
        PENDING_STATE="await_project"
        return
    fi

    # /status
    if echo "$text" | grep -qi "^/status"; then
        if tmux has-session -t orchestrator 2>/dev/null; then
            local last_log
            last_log=$(ls -t "$HOME/.claude-orchestrator/logs/task_"*.log 2>/dev/null | head -1)
            if [ -n "$last_log" ]; then
                local last_lines
                last_lines=$(tail -5 "$last_log")
                tg_send "🔄 Задача выполняется

Последние записи:
$last_lines"
            else
                tg_send "🔄 Задача выполняется"
            fi
        else
            tg_send "💤 Нет активных задач. Отправь /task для запуска."
        fi
        return
    fi

    # /stop
    if echo "$text" | grep -qi "^/stop"; then
        if tmux has-session -t orchestrator 2>/dev/null; then
            tmux kill-session -t orchestrator
            tg_send "🛑 Задача остановлена."
            log "Задача остановлена пользователем"
        else
            tg_send "Нет активных задач."
        fi
        return
    fi

    # /projects
    if echo "$text" | grep -qi "^/projects"; then
        local projects
        projects=$(find "$HOME/projects" -maxdepth 1 -mindepth 1 -type d -printf "%f\n" 2>/dev/null | sort)
        if [ -z "$projects" ]; then
            tg_send "Нет проектов. Создай: /newproject имя"
        else
            tg_send "📂 Проекты:

$projects

Используй: /task ~/projects/имя :: описание задачи"
        fi
        return
    fi

    # /newproject
    if echo "$text" | grep -qi "^/newproject"; then
        local name
        name=$(echo "$text" | sed 's|^/newproject\s*||i' | xargs)
        if [ -z "$name" ]; then
            tg_send "Укажи имя: /newproject myapp"
            return
        fi
        mkdir -p "$HOME/projects/$name"
        tg_send "✅ Проект создан: ~/projects/$name"
        log "Создан проект: $name"
        return
    fi

    # /logs
    if echo "$text" | grep -qi "^/logs"; then
        local last_log
        last_log=$(ls -t "$HOME/.claude-orchestrator/logs/task_"*.log 2>/dev/null | head -1)
        if [ -n "$last_log" ]; then
            local content
            content=$(tail -30 "$last_log")
            tg_send "📋 Последний лог:

$content"
        else
            tg_send "Логов пока нет."
        fi
        return
    fi

    # Ответ на вопрос о проекте
    if [ "$PENDING_STATE" = "await_project" ]; then
        local projects_list
        projects_list=$(find "$HOME/projects" -maxdepth 1 -mindepth 1 -type d -printf "%f\n" 2>/dev/null | sort)

        # new <имя> — создать новый
        if echo "$text" | grep -qi "^new "; then
            local name
            name=$(echo "$text" | sed 's/^new\s*//i' | xargs)
            mkdir -p "$HOME/projects/$name"
            tg_send "✅ Проект создан: ~/projects/$name"
            start_task "$HOME/projects/$name" "$PENDING_TASK"
            return
        fi

        # Номер
        if echo "$text" | grep -qE "^[0-9]+$"; then
            local chosen
            chosen=$(echo "$projects_list" | sed -n "${text}p")
            if [ -n "$chosen" ]; then
                start_task "$HOME/projects/$chosen" "$PENDING_TASK"
                return
            fi
        fi

        # Имя проекта
        if echo "$projects_list" | grep -qx "$text"; then
            start_task "$HOME/projects/$text" "$PENDING_TASK"
            return
        fi

        tg_send "Не нашёл такой проект. Отправь номер, имя или new <имя>"
        return
    fi

    if [ "$PENDING_STATE" = "await_new_project" ]; then
        local name
        name=$(echo "$text" | xargs)
        mkdir -p "$HOME/projects/$name"
        tg_send "✅ Проект создан: ~/projects/$name"
        start_task "$HOME/projects/$name" "$PENDING_TASK"
        return
    fi

    # Если задача активна — это ответ на вопрос менеджера
    if tmux has-session -t orchestrator 2>/dev/null; then
        return
    fi

    # Неизвестная команда
    tg_send "Не понял. Отправь /help для списка команд.

Быстрый старт: /task Описание задачи"
}

# ── Основной цикл ────────────────────────────────────────────────────────────

run_listener() {
    log "Listener запущен"
    tg_send "🟢 Orchestrator онлайн. Отправь /help для справки."

    # Получаем начальный offset
    local updates offset
    updates=$(curl -s "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/getUpdates?offset=-1")
    local current_id
    current_id=$(echo "$updates" | jq -r '.result[-1].update_id // 0')
    offset=$((current_id + 1))

    while true; do
        updates=$(curl -s "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/getUpdates?offset=$offset&timeout=30" 2>/dev/null)

        if [ -z "$updates" ]; then
            sleep 5
            continue
        fi

        local message_count
        message_count=$(echo "$updates" | jq '.result | length')

        for i in $(seq 0 $((message_count - 1))); do
            local chat_id text update_id
            chat_id=$(echo "$updates" | jq -r ".result[$i].message.chat.id // 0")
            text=$(echo "$updates" | jq -r ".result[$i].message.text // empty")
            update_id=$(echo "$updates" | jq -r ".result[$i].update_id")

            offset=$((update_id + 1))

            # Игнорируем чужие чаты
            if [ "$chat_id" != "$TELEGRAM_CHAT_ID" ]; then
                continue
            fi

            if [ -n "$text" ]; then
                if tmux has-session -t orchestrator 2>/dev/null; then
                    # Задача активна — обрабатываем только команды
                    if echo "$text" | grep -qi "^/"; then
                        handle_message "$text"
                    fi
                else
                    handle_message "$text"
                fi
            fi
        done

        sleep 1
    done
}

# ── Управление демоном ────────────────────────────────────────────────────────

case "${1:-}" in
    start)
        if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
            echo "Listener уже запущен (PID: $(cat "$PIDFILE"))"
            exit 1
        fi
        echo "Запускаю listener..."
        nohup "$0" run >> "$LOGFILE" 2>&1 &
        echo $! > "$PIDFILE"
        echo "Listener запущен (PID: $!)"
        echo "Лог: tail -f $LOGFILE"
        ;;
    stop)
        if [ -f "$PIDFILE" ]; then
            kill "$(cat "$PIDFILE")" 2>/dev/null
            rm -f "$PIDFILE"
            echo "Listener остановлен"
        else
            echo "Listener не запущен"
        fi
        ;;
    restart)
        "$0" stop
        sleep 1
        "$0" start
        ;;
    status)
        if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
            echo "Listener запущен (PID: $(cat "$PIDFILE"))"
        else
            echo "Listener не запущен"
        fi
        ;;
    run)
        run_listener
        ;;
    *)
        echo "Использование: $0 {start|stop|restart|status}"
        echo ""
        echo "  start   — запустить в фоне"
        echo "  stop    — остановить"
        echo "  restart — перезапустить"
        echo "  status  — проверить статус"
        ;;
esac
