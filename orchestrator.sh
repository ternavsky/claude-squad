#!/bin/bash
# ============================================================================
# Claude Code Multi-Agent Orchestrator с Telegram-уведомлениями
# Менеджер → [Одобрение ТЗ] → [Указания QA] → Программист → QA → цикл → Отчёт
# ============================================================================

# ── Конфигурация ──────────────────────────────────────────────────────────────
TELEGRAM_BOT_TOKEN="${TELEGRAM_BOT_TOKEN:?Установи TELEGRAM_BOT_TOKEN}"
TELEGRAM_CHAT_ID="${TELEGRAM_CHAT_ID:?Установи TELEGRAM_CHAT_ID}"
MAX_QA_ITERATIONS="${MAX_QA_ITERATIONS:-5}"
MAX_TURNS_PER_AGENT="${MAX_TURNS_PER_AGENT:-25}"
PROJECT_DIR="${1:-.}"
LOG_DIR="$HOME/.claude-orchestrator/logs"
REPORTS_DIR="$HOME/.claude-orchestrator/reports"
TMP_DIR="$HOME/.claude-orchestrator/tmp"

mkdir -p "$LOG_DIR" "$REPORTS_DIR" "$TMP_DIR"

TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_FILE="$LOG_DIR/task_$TIMESTAMP.log"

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

tg_ask() {
    local question="$1"
    tg_send "$question"

    local updates offset
    updates=$(curl -s "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/getUpdates?offset=-1")
    local current_id
    current_id=$(echo "$updates" | jq -r '.result[-1].update_id // 0')
    offset=$((current_id + 1))

    while true; do
        updates=$(curl -s "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/getUpdates?offset=$offset&timeout=30")
        local result
        result=$(echo "$updates" | jq -r ".result[] | select(.message.chat.id == $TELEGRAM_CHAT_ID) | .message.text" 2>/dev/null | head -1)

        if [ -n "$result" ] && [ "$result" != "null" ]; then
            local new_id
            new_id=$(echo "$updates" | jq -r '.result[-1].update_id')
            offset=$((new_id + 1))
            echo "$result"
            return 0
        fi
        sleep 2
    done
}

# ── Вспомогательные функции ───────────────────────────────────────────────────

log() {
    echo "[$(date '+%H:%M:%S')] [$1] $2" | tee -a "$LOG_FILE"
}

run_agent() {
    local agent_name="$1"
    local system_prompt_file="$2"
    local user_prompt_file="$3"
    local allowed_tools="${4:-Read,Bash}"

    log "AGENT" "Запуск: $agent_name"

    local result_file="$TMP_DIR/result_${agent_name}_$$.txt"
    local error_file="$TMP_DIR/error_${agent_name}_$$.txt"

    local combined_file="$TMP_DIR/prompt_${agent_name}_$$.txt"
    {
        echo "=== ТВОЯ РОЛЬ ==="
        cat "$system_prompt_file"
        echo ""
        echo "=== ЗАДАЧА ==="
        cat "$user_prompt_file"
    } > "$combined_file"

    local prompt_text
    prompt_text=$(cat "$combined_file")

    cd "$PROJECT_DIR"
    claude -p "$prompt_text" \
        --allowedTools "$allowed_tools" \
        --max-turns "$MAX_TURNS_PER_AGENT" \
        --output-format text \
        > "$result_file" 2> "$error_file"

    local exit_code=$?

    if [ $exit_code -ne 0 ]; then
        log "ERROR" "$agent_name завершился с ошибкой (код $exit_code)"
        log "ERROR" "stderr: $(cat "$error_file")"
        tg_send "🔴 Ошибка в агенте $agent_name (код $exit_code).
$(tail -5 "$error_file")"
        rm -f "$combined_file" "$error_file"
        return 1
    fi

    log "AGENT" "$agent_name завершён"

    cat "$result_file"
    rm -f "$combined_file" "$result_file" "$error_file"
    return 0
}

# ── Системные промпты ─────────────────────────────────────────────────────────

write_prompts() {
    cat > "$TMP_DIR/system_manager.txt" << 'PROMPT'
Ты — опытный менеджер проекта. Общайся на русском языке.

Твоя задача:
1. Проанализировать запрос пользователя
2. Задать уточняющие вопросы если нужны — сформулируй их чётко и кратко
3. Сформировать детальное ТЗ для программиста

Формат ТЗ:
## Задача
[краткое описание]

## Требования
- [конкретные пункты]

## Acceptance Criteria
- [критерии приёмки]

## Edge Cases
- [граничные случаи]

Если тебе нужно задать вопросы пользователю, начни ответ СТРОГО с QUESTIONS: на первой строке и перечисли вопросы.
Если ТЗ готово, начни ответ СТРОГО с SPEC: на первой строке и далее ТЗ.
PROMPT

    cat > "$TMP_DIR/system_programmer.txt" << 'PROMPT'
Ты — senior-разработчик. Работай молча и эффективно.

Правила:
- Получаешь ТЗ и реализуешь его
- Пиши чистый, читаемый код с комментариями
- Обрабатывай ошибки и edge cases
- Следуй существующим паттернам проекта
- Если получаешь замечания от QA — исправляй их все
- Создавай файлы в рабочей директории

После завершения выведи краткое описание что сделал.
PROMPT

    cat > "$TMP_DIR/system_qa.txt" << 'PROMPT'
Ты — senior QA-инженер. Будь дотошным но справедливым. Отвечай на русском.

Проверяй:
1. Функциональность — код соответствует ТЗ?
2. Edge cases — граничные случаи обработаны?
3. Обработка ошибок — ошибки ловятся корректно?
4. Безопасность — нет инъекций, утечек, небезопасных операций?
5. Качество кода — читаемость, именование, структура
6. Производительность — нет очевидных проблем?

Инструменты тестирования:
- Для API и серверов: запусти сервер в фоне (node app.js &), протестируй через curl, после проверки убей процесс (kill %1 или pkill -f)
- Для UI и форм: напиши и запусти Playwright-тест. Пример:
  const { chromium } = require('playwright');
  (async () => {
    const browser = await chromium.launch();
    const page = await browser.newPage();
    await page.goto('http://localhost:3000');
    await page.fill('input[name="email"]', 'test@test.com');
    await page.click('button[type="submit"]');
    const result = await page.textContent('.result');
    console.log('Result:', result);
    await browser.close();
  })();
- Для скриптов: запусти с разными аргументами и проверь вывод
- Всегда устанавливай зависимости (npm install) перед запуском
- Всегда убивай фоновые процессы после тестирования

Формат ответа:
Если есть замечания, начни ответ СТРОГО с ISSUES: на первой строке и перечисли:
- [CRITICAL] описание (блокирует)
- [MAJOR] описание (блокирует)
- [MINOR] описание (не блокирует)

Если всё хорошо, начни ответ СТРОГО с APPROVED: на первой строке.

CRITICAL и MAJOR блокируют приёмку. MINOR — только заметки.
PROMPT
}

# ── Основной пайплайн ────────────────────────────────────────────────────────

main() {
    local task_description="$1"

    log "START" "=== Новая задача ==="
    log "START" "Директория: $PROJECT_DIR"
    log "START" "Описание: $task_description"

    write_prompts

    tg_send "🚀 Новая задача запущена

$task_description

Менеджер анализирует задачу..."

    # ── Фаза 1: Менеджер формирует ТЗ ────────────────────────────────────

    log "PHASE" "Фаза 1: Менеджер формирует ТЗ"

    local spec=""
    local user_prompt_file="$TMP_DIR/user_prompt.txt"
    echo "$task_description" > "$user_prompt_file"

    local attempt=0
    local max_attempts=5

    while [ $attempt -lt $max_attempts ]; do
        attempt=$((attempt + 1))

        local manager_response
        manager_response=$(run_agent "manager" "$TMP_DIR/system_manager.txt" "$user_prompt_file" "Read,Bash")

        if [ $? -ne 0 ]; then
            tg_send "🔴 Менеджер упал. Логи: $LOG_FILE"
            exit 1
        fi

        local first_line
        first_line=$(echo "$manager_response" | head -1)

        if echo "$first_line" | grep -qi "^QUESTIONS:"; then
            local questions
            questions=$(echo "$manager_response" | tail -n +2)
            log "MANAGER" "Менеджер задаёт вопросы (попытка $attempt)"

            local user_answer
            user_answer=$(tg_ask "❓ Менеджер спрашивает:

$questions

Отправь ответ в этот чат.")

            tg_send "✅ Принято. Продолжаю..."

            cat > "$user_prompt_file" << EOF
Исходная задача: $task_description

Мои вопросы были:
$questions

Ответы пользователя:
$user_answer

Теперь сформируй полное ТЗ. Начни ответ СТРОГО с SPEC: на первой строке.
EOF
        elif echo "$first_line" | grep -qi "^SPEC:"; then
            spec=$(echo "$manager_response" | tail -n +2)
            log "MANAGER" "ТЗ сформировано"
            break
        else
            spec="$manager_response"
            log "MANAGER" "ТЗ сформировано (свободный формат)"
            break
        fi
    done

    if [ -z "$spec" ]; then
        tg_send "🔴 Не удалось сформировать ТЗ за $max_attempts попыток."
        exit 1
    fi

    # ── Фаза 1.5: Одобрение ТЗ ───────────────────────────────────────────

    log "PHASE" "Фаза 1.5: Одобрение ТЗ"

    local spec_approved=false

    while [ "$spec_approved" = false ]; do
        local spec_preview
        spec_preview=$(echo "$spec" | head -50)

        local approval
        approval=$(tg_ask "📋 ТЗ от менеджера:

$spec_preview

Одобряешь? Ответь да или напиши замечания.")

        if echo "$approval" | grep -qiE "^да$|^ок$|^yes$|^одобр|^подтв|^ладно|^го$|^давай$|^норм|^ys|^lf|^ok"; then
            spec_approved=true
            log "APPROVAL" "ТЗ одобрено пользователем"

            # Спрашиваем указания для QA
            local qa_instructions
            qa_instructions=$(tg_ask "✅ ТЗ одобрено.

Есть особые указания для QA? Например:
- протестировать форму через браузер
- проверить совместимость с macOS
- обратить внимание на безопасность

Ответь нет или напиши указания.")

            if echo "$qa_instructions" | grep -qiE "^нет$|^no$|^-$|^не$|^нету$"; then
                log "QA_INSTRUCTIONS" "Без дополнительных указаний"
            else
                log "QA_INSTRUCTIONS" "$qa_instructions"
                echo "" >> "$TMP_DIR/system_qa.txt"
                echo "=== ДОПОЛНИТЕЛЬНЫЕ УКАЗАНИЯ ОТ ПОЛЬЗОВАТЕЛЯ ===" >> "$TMP_DIR/system_qa.txt"
                echo "$qa_instructions" >> "$TMP_DIR/system_qa.txt"
                tg_send "📝 Указания добавлены для QA."
            fi

            tg_send "👨‍💻 Передаю программисту..."
        else
            log "APPROVAL" "Пользователь внёс правки: $approval"
            tg_send "📝 Менеджер корректирует ТЗ..."

            cat > "$user_prompt_file" << EOF
Исходная задача: $task_description

Текущее ТЗ:
$spec

Замечания пользователя:
$approval

Скорректируй ТЗ с учётом замечаний. Начни ответ СТРОГО с SPEC: на первой строке.
EOF

            local corrected
            corrected=$(run_agent "manager" "$TMP_DIR/system_manager.txt" "$user_prompt_file" "Read,Bash")

            if [ $? -ne 0 ]; then
                tg_send "🔴 Менеджер упал при корректировке. Логи: $LOG_FILE"
                exit 1
            fi

            if echo "$corrected" | head -1 | grep -qi "^SPEC:"; then
                spec=$(echo "$corrected" | tail -n +2)
            else
                spec="$corrected"
            fi

            log "MANAGER" "ТЗ скорректировано"
        fi
    done

    echo "$spec" > "$TMP_DIR/spec.txt"
    log "SPEC" "ТЗ сохранено"

    # ── Фаза 2: Программист + QA цикл ────────────────────────────────────

    log "PHASE" "Фаза 2: Разработка и QA"

    cat > "$TMP_DIR/task_programmer.txt" << EOF
Реализуй следующее ТЗ:

$spec
EOF

    local iteration=0
    local qa_approved=false

    while [ "$iteration" -lt "$MAX_QA_ITERATIONS" ]; do
        iteration=$((iteration + 1))
        log "ITERATION" "-- Итерация $iteration/$MAX_QA_ITERATIONS --"
        tg_send "👨‍💻 Итерация $iteration/$MAX_QA_ITERATIONS — программист работает..."

        local code_result
        code_result=$(run_agent "programmer" "$TMP_DIR/system_programmer.txt" \
            "$TMP_DIR/task_programmer.txt" "Read,Edit,Write,Bash")

        if [ $? -ne 0 ]; then
            tg_send "🔴 Программист упал на итерации $iteration."
            exit 1
        fi

        log "PROGRAMMER" "Код написан, передаю QA"
        tg_send "🔍 QA проверяет код (итерация $iteration)..."

        cat > "$TMP_DIR/task_qa.txt" << EOF
Проверь реализацию по ТЗ.

ТЗ:
$spec

Что сделал программист:
$code_result

Проверь файлы в рабочей директории. Запусти код если возможно.
Для проверки UI используй Playwright (headless chromium).
Ответь СТРОГО начав первую строку с APPROVED: или ISSUES:
EOF

        local qa_result
        qa_result=$(run_agent "qa" "$TMP_DIR/system_qa.txt" \
            "$TMP_DIR/task_qa.txt" "Read,Bash")

        if [ $? -ne 0 ]; then
            tg_send "🔴 QA упал на итерации $iteration."
            exit 1
        fi

        local first_line
        first_line=$(echo "$qa_result" | head -1)

        if echo "$first_line" | grep -qi "^APPROVED"; then
            qa_approved=true
            log "QA" "Код одобрен на итерации $iteration"
            tg_send "✅ QA одобрил код на итерации $iteration!"
            break
        else
            local issues
            issues=$(echo "$qa_result" | tail -n +2)
            log "QA" "Замечания найдены"

            if echo "$qa_result" | grep -qiE "\[CRITICAL\]|\[MAJOR\]"; then
                tg_send "⚠️ QA нашёл замечания (итерация $iteration):

$(echo "$issues" | head -20)"

                cat > "$TMP_DIR/task_programmer.txt" << EOF
Исправь замечания QA. Не пиши код с нуля — исправь существующие файлы.

Замечания QA:
$issues

Исходное ТЗ:
$spec
EOF
            else
                qa_approved=true
                log "QA" "Только minor замечания, код принят"
                tg_send "✅ QA одобрил код (только minor замечания)"
                break
            fi
        fi
    done

    if [ "$qa_approved" = false ]; then
        tg_send "🔴 Задача не завершена — лимит итераций QA ($MAX_QA_ITERATIONS).
Логи: $LOG_FILE"
        exit 1
    fi

    # ── Фаза 3: Отчёт менеджера ──────────────────────────────────────────

    log "PHASE" "Фаза 3: Отчёт"

    cat > "$TMP_DIR/task_report.txt" << EOF
Сформируй краткий отчёт о выполненной задаче на русском языке.

Исходная задача: $task_description
Количество итераций QA: $iteration
Статус: выполнено, одобрено QA

Формат:
## Отчёт
### Что сделано
### Что проверено
### Итого
EOF

    local report
    report=$(run_agent "report" "$TMP_DIR/system_manager.txt" \
        "$TMP_DIR/task_report.txt" "Read")

    local report_file="$REPORTS_DIR/report_$TIMESTAMP.md"
    echo "$report" > "$report_file"
    log "REPORT" "Отчёт: $report_file"

    tg_send "📊 Задача выполнена!

$report"

    tg_send "📁 Логи: $LOG_FILE
📄 Отчёт: $report_file"

    rm -f "$TMP_DIR"/prompt_*.txt "$TMP_DIR"/result_*.txt "$TMP_DIR"/error_*.txt
    rm -f "$TMP_DIR"/task_*.txt "$TMP_DIR"/user_prompt.txt "$TMP_DIR"/spec.txt

    log "DONE" "=== Задача завершена ==="
}

# ── Точка входа ───────────────────────────────────────────────────────────────

if [ $# -lt 2 ]; then
    echo "Использование: $0 <директория_проекта> <описание_задачи>"
    echo ""
    echo "Пример:"
    echo "  $0 ~/projects/myapp \"Добавить валидацию email\""
    exit 1
fi

if ! command -v claude &> /dev/null; then
    echo "ERROR: Claude Code не найден"
    exit 1
fi

if ! command -v jq &> /dev/null; then
    echo "ERROR: jq не найден. Установи: apt install jq"
    exit 1
fi

PROJECT_DIR="$1"
shift
main "$*"
