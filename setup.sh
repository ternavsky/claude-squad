#!/bin/bash
# ============================================================================
# Настройка окружения для Claude Code Multi-Agent Orchestrator
# ============================================================================

set -euo pipefail

echo "╔══════════════════════════════════════════════════════════╗"
echo "║  Claude Code Multi-Agent Orchestrator — Настройка       ║"
echo "╚══════════════════════════════════════════════════════════╝"
echo ""

CONFIG_FILE="$HOME/.claude-orchestrator/config.env"
mkdir -p "$HOME/.claude-orchestrator/logs"
mkdir -p "$HOME/.claude-orchestrator/reports"

# ── Шаг 1: Telegram Bot ──────────────────────────────────────────────────────

echo "── Шаг 1: Настройка Telegram-бота ──"
echo ""
echo "1. Открой Telegram и найди @BotFather"
echo "2. Отправь /newbot"
echo "3. Задай имя и username для бота"
echo "4. Скопируй токен (формат: 123456789:ABCdefGhIjKlmNoPqRsTuVwXyZ)"
echo ""
read -p "Вставь токен бота: " BOT_TOKEN

echo ""
echo "Теперь нужен твой Chat ID."
echo "1. Найди бота @userinfobot в Telegram"
echo "2. Отправь ему /start"
echo "3. Он ответит с твоим ID (число)"
echo ""
echo "Или: отправь любое сообщение своему новому боту,"
echo "     затем нажми Enter и скрипт попробует определить ID автоматически."
echo ""
read -p "Вставь Chat ID (или нажми Enter для автоопределения): " CHAT_ID

if [ -z "$CHAT_ID" ]; then
    echo "Определяю Chat ID..."
    sleep 2
    CHAT_ID=$(curl -s "https://api.telegram.org/bot${BOT_TOKEN}/getUpdates" \
        | jq -r '.result[-1].message.chat.id // empty')

    if [ -z "$CHAT_ID" ]; then
        echo "Не удалось определить. Отправь сообщение боту и попробуй снова."
        exit 1
    fi
    echo "Найден Chat ID: $CHAT_ID"
fi

# Тест отправки
echo ""
echo "Отправляю тестовое сообщение..."
RESPONSE=$(curl -s -X POST "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
    -d chat_id="$CHAT_ID" \
    -d text="🤖 Orchestrator подключён! Тестовое сообщение." \
    -d parse_mode="Markdown")

if echo "$RESPONSE" | jq -e '.ok' > /dev/null 2>&1; then
    echo "✅ Telegram работает! Проверь сообщение в чате."
else
    echo "❌ Ошибка отправки. Проверь токен и Chat ID."
    echo "$RESPONSE" | jq .
    exit 1
fi

# ── Шаг 2: Claude Code ───────────────────────────────────────────────────────

echo ""
echo "── Шаг 2: Проверка Claude Code ──"

if command -v claude &> /dev/null; then
    CLAUDE_VERSION=$(claude --version 2>/dev/null || echo "unknown")
    echo "✅ Claude Code установлен: $CLAUDE_VERSION"
else
    echo "❌ Claude Code не найден."
    echo "   Установи: curl -fsSL https://claude.ai/install.sh | bash"
    exit 1
fi

# Проверка аутентификации
echo "Проверяю аутентификацию..."
TEST_RESULT=$(claude -p "Ответь одним словом: работает" --output-format text 2>&1) || true

if echo "$TEST_RESULT" | grep -qi "работает\|work\|hello\|yes"; then
    echo "✅ Claude Code аутентифицирован"
else
    echo "⚠️  Возможно, Claude Code не аутентифицирован."
    echo "   Запусти: claude /login"
    echo "   Или установи CLAUDE_CODE_OAUTH_TOKEN"
fi

# ── Шаг 3: Зависимости ───────────────────────────────────────────────────────

echo ""
echo "── Шаг 3: Проверка зависимостей ──"

for cmd in jq curl tmux; do
    if command -v "$cmd" &> /dev/null; then
        echo "✅ $cmd"
    else
        echo "❌ $cmd — устанавливаю..."
        sudo apt install -y "$cmd" 2>/dev/null || echo "   Установи вручную: sudo apt install $cmd"
    fi
done

# ── Шаг 4: Сохранение конфигурации ───────────────────────────────────────────

echo ""
echo "── Шаг 4: Сохранение конфигурации ──"

cat > "$CONFIG_FILE" << EOF
# Claude Code Multi-Agent Orchestrator — конфигурация
# Сгенерировано: $(date)

export TELEGRAM_BOT_TOKEN="$BOT_TOKEN"
export TELEGRAM_CHAT_ID="$CHAT_ID"
export MAX_QA_ITERATIONS=5
EOF

chmod 600 "$CONFIG_FILE"

# Добавляем source в .bashrc если ещё нет
if ! grep -q "claude-orchestrator/config.env" "$HOME/.bashrc" 2>/dev/null; then
    echo "" >> "$HOME/.bashrc"
    echo "# Claude Code Orchestrator" >> "$HOME/.bashrc"
    echo "[ -f $CONFIG_FILE ] && source $CONFIG_FILE" >> "$HOME/.bashrc"
fi

echo "✅ Конфигурация сохранена: $CONFIG_FILE"

# ── Итог ──────────────────────────────────────────────────────────────────────

echo ""
echo "╔══════════════════════════════════════════════════════════╗"
echo "║  ✅ Настройка завершена!                                ║"
echo "╚══════════════════════════════════════════════════════════╝"
echo ""
echo "Применить конфигурацию:"
echo "  source $CONFIG_FILE"
echo ""
echo "Запустить задачу:"
echo "  ./orchestrator.sh ~/project \"Описание задачи\""
echo ""
echo "Запустить в фоне (через tmux):"
echo "  tmux new -s task -d './orchestrator.sh ~/project \"Описание\"'"
echo ""
echo "Подключиться к сессии:"
echo "  tmux attach -t task"
