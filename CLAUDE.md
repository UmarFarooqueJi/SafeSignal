# Claude Code Project Context
@AGENTS.md

## Stack & Architecture
- Runtime: Node.js (v18+) with Express
- Security: JWT (JSON Web Tokens) with 7-day expiration + bcryptjs password hashing (salt rounds: 10)
- AI & Grounding: OpenAI SDK with model constraints and RAG keyword grounding
- Agent Loop: Autonomous tool-calling engine with human approval gate and budget guards (`max_turns: 5`, `too_many_failures: 3`)

## Essential Commands
- Start Server: `npm start`
- Run Tests: `npm test`
- Development Mode: `npm run dev`

## Safe Coding Guidelines for Claude Code
1. Never read, log, or commit `.env` or production credentials.
2. Maintain clean separation between read-only tools (`search_events`) and write/mutation tools (`create_invoice_draft`).
3. Always return structured stop reasons (`goal_achieved`, `max_turns`, `too_many_failures`, `human_gate`).
4. Avoid broad refactorings; keep PR diffs minimal and scoped to the task.
