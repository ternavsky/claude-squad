# claude-squad

Multi-agent orchestrator for Claude Code: Manager → Developer → QA pipeline with Telegram bot control.

Run it on a home server, send tasks from your phone, get results in Telegram. No API keys needed — works with your Claude Pro/Max subscription.

## How It Works

```
You (Telegram)                          Server
     │                                    │
     ├── /task Add JWT auth ────────────► listener.sh
     │                                    │ └── orchestrator.sh
     │◄── 📂 Which project? ────────────│      │
     ├── 1 ─────────────────────────────►│      │
     │                                    │      ├── Manager: analyzes task
     │◄── ❓ Manager asks questions ────│      │
     ├── answer ────────────────────────►│      │
     │                                    │      ├── Manager: creates spec
     │◄── 📋 Spec for approval ─────────│      │
     ├── "yes" or corrections ──────────►│      │
     │                                    │      ├── QA instructions?
     │◄── Any special QA instructions? ─│      │
     ├── "test the form via browser" ───►│      │
     │                                    │      ├── Developer: writes code
     │◄── 👨‍💻 Developer working... ─────│      │
     │                                    │      ├── QA: reviews & tests
     │◄── 🔍 QA reviewing... ───────────│      │   ├── issues → Developer
     │◄── ⚠️ QA found issues ───────────│      │   └── loop until approved
     │                                    │      │
     │◄── ✅ QA approved! ──────────────│      │
     │                                    │      └── Manager: final report
     │◄── 📊 Report ────────────────────│
```

## Features

- **Three-agent pipeline**: Manager (specs & reports) → Developer (implementation) → QA (review & testing)
- **Telegram bot control**: send tasks, answer questions, approve specs — all from your phone
- **Spec approval**: review and correct the spec before development starts
- **Custom QA instructions**: add per-task testing focus (security, performance, browser testing, etc.)
- **QA loop**: automatic Developer ↔ QA cycle until code is approved (up to 5 iterations)
- **UI testing**: QA can test forms and pages using Playwright with headless Chromium
- **API testing**: QA launches servers, tests with curl, cleans up processes
- **Background execution**: runs in tmux via systemd — survives SSH disconnects and reboots
- **Project management**: create and switch between projects via Telegram
- **Logging & reports**: every task produces a detailed log and a manager's report

## Requirements

- Linux server (Ubuntu 22.04+, LXC, VM, or bare metal)
- [Claude Code CLI](https://claude.ai/install.sh) with Pro or Max subscription
- Node.js 18+ (for Playwright)
- `jq`, `curl`, `tmux`, `git`

## Installation

### 1. Install dependencies

```bash
sudo apt update && sudo apt install -y jq curl tmux git
```

### 2. Install Claude Code

```bash
curl -fsSL https://claude.ai/install.sh | bash
source ~/.bashrc
```

### 3. Authenticate Claude Code (headless)

On your local machine (with a browser):

```bash
claude setup-token
```

On the server:

```bash
echo 'export CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat01-...' >> ~/.bashrc
source ~/.bashrc

# Verify
claude -p "say ok" --output-format text
```

### 4. Install Playwright (optional, for UI testing)

```bash
npm install -g playwright
npx playwright install --with-deps chromium
```

### 5. Clone and set up

```bash
git clone https://github.com/ternavsky/claude-squad.git
cd claude-squad
chmod +x orchestrator.sh listener.sh setup.sh

# Interactive setup — creates Telegram bot, checks dependencies
./setup.sh
```

### 6. Enable systemd service

```bash
# Create env file for systemd (no 'export' keyword)
sed 's/^export //' ~/.claude-orchestrator/config.env > ~/.claude-orchestrator/config.systemd.env
echo 'CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat01-...' >> ~/.claude-orchestrator/config.systemd.env
echo 'PATH=/root/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin' >> ~/.claude-orchestrator/config.systemd.env

# Install and start service
cp claude-orchestrator.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable claude-orchestrator
systemctl start claude-orchestrator
```

## Telegram Commands

| Command | Description |
|---------|-------------|
| `/task <description>` | Start a new task (will ask which project) |
| `/task <path> :: <description>` | Start a task in a specific project |
| `/status` | Check current task progress |
| `/stop` | Stop the running task |
| `/projects` | List all projects |
| `/newproject <name>` | Create a new project |
| `/logs` | Show recent log entries |
| `/help` | Show all commands |

## Task Lifecycle

1. **You** send `/task Add user registration with email validation`
2. **Bot** asks which project to work in
3. **Manager** analyzes the task, may ask clarifying questions
4. **Manager** produces a detailed spec with requirements, acceptance criteria, and edge cases
5. **You** review the spec — approve or request corrections
6. **You** optionally add QA instructions (e.g., "test the form in a browser")
7. **Developer** implements the spec, creates files, installs dependencies
8. **QA** reviews code, runs tests (curl, Playwright, direct execution)
9. If QA finds critical/major issues → **Developer** fixes → **QA** re-reviews (up to 5 iterations)
10. **Manager** produces a final report
11. **You** receive the report in Telegram

## File Structure

```
~/
├── orchestrator.sh                     # Agent pipeline (Manager → Dev → QA)
├── listener.sh                         # Telegram bot daemon
├── setup.sh                            # Interactive setup wizard
├── .claude-orchestrator/
│   ├── config.env                      # Telegram tokens (for shell)
│   ├── config.systemd.env              # Telegram tokens (for systemd)
│   ├── logs/
│   │   └── task_20260408_143022.log    # Per-task logs
│   ├── reports/
│   │   └── report_20260408_143022.md   # Manager reports
│   └── tmp/                            # Temporary prompt files
└── projects/
    ├── myapp/                          # Your projects
    └── another-project/
```

## Configuration

Environment variables in `config.env`:

| Variable | Description | Default |
|----------|-------------|---------|
| `TELEGRAM_BOT_TOKEN` | Bot token from @BotFather | required |
| `TELEGRAM_CHAT_ID` | Your Telegram user ID | required |
| `MAX_QA_ITERATIONS` | Max Developer ↔ QA cycles | 5 |
| `MAX_TURNS_PER_AGENT` | Max Claude Code turns per agent | 25 |
| `CLAUDE_CODE_OAUTH_TOKEN` | OAuth token for Claude Code | required |

## Troubleshooting

**Bot doesn't respond in Telegram**
- Check service: `systemctl status claude-orchestrator`
- Check listener log: `tail -20 ~/.claude-orchestrator/logs/listener.log`

**Task starts but agent hangs**
- Attach to session: `tmux attach -t orchestrator`
- Check task log: `tail -f ~/.claude-orchestrator/logs/task_*.log`
- May be a Pro plan rate limit — wait a few minutes

**"Claude Code not found" error**
- Add PATH to `config.systemd.env`:
  `PATH=/root/.local/bin:/usr/local/bin:/usr/bin:/bin`

**Playwright times out during install**
- Increase timeout: `PLAYWRIGHT_DOWNLOAD_CONNECTION_TIMEOUT=120000 npx playwright install --with-deps chromium`

## License

MIT
