# BI Copilot — Conversational Agent Over Multi-Source Business Metrics

Day 11 of a daily AI-app build series, focused on Business Intelligence use cases.

A chat agent that answers plain-English questions about business metrics —
revenue, units, marketing spend, web sessions, conversions, bounce rate,
ROAS — by reconciling three independent synthetic data sources on the fly,
routing each question to the right analytical tool, and remembering
conversation context so follow-up questions work without repeating
yourself.

```
you>     what was revenue last week
copilot> Revenue (total) for last week: 24831.4 across 7 day(s).

you>     what about last month?
copilot> Revenue (total) for last month: 108452.9 across 30 day(s).

you>     any anomalies in spend this month?
copilot> Found 1 anomaly day(s) in Marketing spend (2026-07-01 to 2026-07-23): 2026-07-15: spike to 2210.4 (z=3.1)

you>     forecast revenue
copilot> Revenue forecast for the next 7 days (based on the last 30 days, slope +142.3/day): 2026-07-24: 3781.2, 2026-07-25: 3923.5, 2026-07-26: 4065.8, ...
```

## Why this is useful for BI work

Prior days in this series each answered one *kind* of question against one
data source. Real analysts field open-ended, conversational questions
against metrics that live in several disconnected systems at once — an
orders database, a marketing platform's spend export, a product-analytics
API — and they expect to be able to ask a quick follow-up ("and last
month?") without restating the whole question. That's the gap this app
closes:

- **Multi-source reconciliation.** Orders live in SQLite (simulating an
  OLTP export), marketing spend arrives as a CSV (simulating a platform
  export like Google Ads/Meta), and web analytics arrives as JSON
  (simulating a product-analytics API). All three are joined on date into
  one tidy metrics table before any question is answered.
- **Intent routing, not one hard-coded query shape.** A question is
  classified into one of five intents (direct query, compare periods,
  trend, anomaly scan, forecast) and dispatched to a dedicated tool
  function — the same "parse -> route -> call tool -> reply" shape used by
  function-calling LLM agents, implemented here with rule-based parsing
  instead of an LLM API (in the same no-external-API spirit as Day 2's
  NL-to-SQL translator).
- **Conversational memory.** Each session's last metric and period are
  persisted in SQLite, so an underspecified follow-up question inherits
  whatever wasn't restated. This is the piece that makes it feel like a
  conversation rather than a form.

## Complexity tier: agentic tool-routing + multi-source integration (step up from Day 10)

Day 10 was a single continuously-running pipeline (simulate → detect →
forecast → persist → emit) over one execution model. Day 11 keeps the
foundation this series has built (SQLite persistence, REST API, a small
web UI, tests, Docker) but shifts to a different architectural problem:
**multiple heterogeneous data sources reconciled into one queryable layer,
with a routing/orchestration layer that picks from five different
analytical tools per request** and carries state across turns via
per-session conversational memory — something no earlier day needed,
since every prior app answered exactly one kind of question against one
data source.

## Architecture

```
day11-bi-copilot/
├── src/
│   ├── data_sources.py     Loads + reconciles SQLite orders, CSV spend, JSON web analytics into one table
│   ├── intent_parser.py    Rule-based intent classification + metric/period entity extraction
│   ├── session_store.py    SQLite-backed conversation history + per-session context (last metric/period)
│   ├── agent.py            Orchestrator: parse -> resolve missing slots from context -> call tool -> reply
│   ├── tools/
│   │   ├── query_tool.py      Direct metric lookup over a date range
│   │   ├── compare_tool.py    Metric across two periods, with % change
│   │   ├── trend_tool.py      Linear-regression trend direction/slope over a window
│   │   ├── anomaly_tool.py    Z-score anomaly scan against the full-history baseline
│   │   └── forecast_tool.py   OLS one-week-ahead forecast from the last 30 days
│   ├── server.py            Flask app: chat UI + REST API
│   └── cli.py               argparse CLI: chat / ask / serve / report
├── templates/
│   └── chat.html            Minimal browser chat UI (fetch-based, no build step)
├── tests/
│   ├── test_data_sources.py
│   ├── test_intent_parser.py
│   ├── test_tools.py
│   └── test_agent.py
├── data/
│   ├── orders_sample.csv       Synthetic OLTP-style export (loaded into SQLite at runtime)
│   ├── marketing_spend.csv     Synthetic marketing platform export
│   ├── web_analytics.json      Synthetic product-analytics export
│   └── orders_seed.sql         Schema reference for the orders table
├── requirements.txt
├── Dockerfile
└── README.md
```

**Request flow:** a message comes in (chat UI, REST API, or CLI) →
`intent_parser.parse` classifies the intent and extracts whatever
metric/period it can find in the text → `agent.handle_message` fills in
any missing metric or period from that session's stored context (falling
back to a sensible default, e.g. "last 7 days", if there's no context
either) → the matching tool in `src/tools/` runs against the reconciled
metrics table → the result is formatted into a plain-English reply →
the turn and the session's new context are persisted to SQLite.

## How to run

Requires Python 3.10+.

```bash
cd day11-bi-copilot
pip install -r requirements.txt

# Interactive terminal chat
python -m src.cli chat

# One-shot question (useful for scripting)
python -m src.cli ask "what was revenue last week"

# Launch the web chat UI + REST API
python -m src.cli serve --port 5011
# then open http://127.0.0.1:5011

# Print a session's conversation history
python -m src.cli report <session-id>
```

### With Docker

```bash
cd day11-bi-copilot
docker build -t bi-copilot .
docker run -p 5011:5011 bi-copilot
# open http://127.0.0.1:5011
```

## REST API

| Method | Path | Description |
|---|---|---|
| GET | `/api/health` | Row count + reconciled date range |
| POST | `/api/chat` | `{"message": "...", "session_id": "..."}` -> agent reply + parsed intent/metric/period |
| GET | `/api/history?session_id=...` | Full conversation history for a session |
| GET | `/api/metrics?days=14` | Raw reconciled daily metrics rows |

`session_id` is optional on the first `/api/chat` call — the server
generates one and returns it for the client to reuse on subsequent turns.

## Tests

```bash
pip install -r requirements.txt
pytest
```

Covers: multi-source reconciliation (correct columns, no nulls, ROAS math);
intent parsing for all five intents plus help/unknown fallback and relative
date phrases ("last N days", "this/last week/month"); each tool in
isolation (query aggregation choice, empty-window handling, % change math,
trend direction on the seed data's known upward trend, anomaly detection
against the seed data's deliberately injected spikes, forecast horizon
shape); and the agent's context-resolution behavior across multi-turn
follow-ups.

Note: `data/app.db` is git-ignored (built from the CSV/JSON sample data on
first run). If you see a "disk I/O error" on a network-mounted folder,
copy the project to a local disk path first (same caveat as prior days).

## Next in this series

Day 1 was a single-script anomaly detector; Day 2 added a Flask NL-to-SQL
web UI; Day 3 stepped up to a config-driven reconciliation CLI; Day 4 added
persistent SQLite storage and a live dashboard; Day 5 broadened to three
integrated analyses on one stream; Day 6 introduced multi-stage agent
orchestration; Day 7 added retrieval-augmented QA over documents; Day 8
combined a trained-from-scratch model with unsupervised segmentation; Day 9
added a data-driven orchestration layer with multi-metric evaluation; Day
10 shifted to a streaming, always-on execution model. Day 11 adds
conversational, multi-turn interaction and multi-source reconciliation on
top of that foundation. A natural next step would be wiring this copilot
directly into Day 10's live stream (so it can answer "what's happening
right now" against real-time data) or routing its anomaly/forecast tools
through Day 6's executive-summary agent to auto-narrate what it finds.
