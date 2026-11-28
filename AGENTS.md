# Responsible AI Coding & Development Guidelines

This project was built following responsible AI development practices:
1. **Zero Secret Ingestion:** AI coding assistants never received live API keys or production database credentials.
2. **Line-by-Line Review:** All generated auth routes, password salting, and token generation were manually reviewed and audited.
3. **Deterministic Output:** Structured JSON payloads enforced on all LLM responses.
4. **Grounding & Guardrails:** RAG pipeline enforces source citations and explicit refusal for out-of-context queries.
