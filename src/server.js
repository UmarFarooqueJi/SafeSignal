const express = require('express');
const cors = require('cors');
const dotenv = require('dotenv');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const { OpenAI } = require('openai');

dotenv.config();

const app = express();
app.use(cors());
app.use(express.json());

// Recruiter-ready root status endpoint
app.get('/', (req, res) => {
  res.status(200).json({
    status: 'online',
    service: 'SafeSignal Recruiter-Ready API',
    owner: 'Umar Farooque',
    version: '1.0.0',
    documentation: '/api/docs'
  });
});


const JWT_SECRET = process.env.JWT_SECRET || 'hackindia-secure-jwt-secret-key-2026';
const users = []; // In-memory demo store

// ================= 1. AUTHENTICATION ROUTES =================
app.post('/api/auth/register', async (req, res) => {
  try {
    const { email, password, name } = req.body;
    if (!email || !password) {
      return res.status(400).json({ error: 'Email and password required' });
    }
    const existing = users.find(u => u.email === email);
    if (existing) return res.status(409).json({ error: 'User already exists' });

    const hashedPassword = await bcrypt.hash(password, 10);
    const user = { id: users.length + 1, email, name: name || 'Builder', password: hashedPassword };
    users.push(user);

    const token = jwt.sign({ id: user.id, email: user.email }, JWT_SECRET, { expiresIn: '7d' });
    res.status(201).json({ message: 'User registered', token, user: { id: user.id, email: user.email, name: user.name } });
  } catch (err) {
    res.status(500).json({ error: 'Registration failed' });
  }
});

app.post('/api/auth/login', async (req, res) => {
  try {
    const { email, password } = req.body;
    const user = users.find(u => u.email === email);
    if (!user) return res.status(401).json({ error: 'Invalid credentials' });

    const valid = await bcrypt.compare(password, user.password);
    if (!valid) return res.status(401).json({ error: 'Invalid credentials' });

    const token = jwt.sign({ id: user.id, email: user.email }, JWT_SECRET, { expiresIn: '7d' });
    res.json({ message: 'Signed in successfully', token });
  } catch (err) {
    res.status(500).json({ error: 'Login failed' });
  }
});

function authMiddleware(req, res, next) {
  const authHeader = req.headers.authorization;
  if (!authHeader || !authHeader.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'Unauthorized: missing token' });
  }
  const token = authHeader.split(' ')[1];
  try {
    req.user = jwt.verify(token, JWT_SECRET);
    next();
  } catch (err) {
    return res.status(403).json({ error: 'Forbidden: invalid or expired token' });
  }
}

// ================= 2. LLM API ROUTES =================
const openai = new OpenAI({ apiKey: process.env.OPENAI_API_KEY || 'mock-key' });

app.post('/api/ai/chat', authMiddleware, async (req, res) => {
  try {
    const { message } = req.body;
    if (!message) return res.status(400).json({ error: 'Message required' });

    if (!process.env.OPENAI_API_KEY || process.env.OPENAI_API_KEY.startsWith('mock')) {
      return res.json({ reply: `[AI Assistant]: Processed request for user ${req.user.email}: ${message}` });
    }

    const response = await openai.chat.completions.create({
      model: 'gpt-4o-mini',
      messages: [
        { role: 'system', content: 'You are a helpful hackathon assistant. Keep responses concise.' },
        { role: 'user', content: message }
      ],
      temperature: 0.7,
    });
    res.json({ reply: response.choices[0].message.content });
  } catch (err) {
    res.status(500).json({ error: 'AI generation failed', details: err.message });
  }
});

// ================= 3. GROUNDED RAG QA ROUTES =================
const sampleDocuments = [
  { id: 1, title: 'Hackathon Submission Policy', content: 'Projects must have public GitHub repositories with MIT or Apache licenses. Submissions close at 11:59 PM IST.' },
  { id: 2, title: 'Judging Criteria', content: 'Projects are evaluated on technical execution (40%), innovation (30%), design/UI (20%), and presentation (10%).' },
  { id: 3, title: 'Refund and Prize Terms', content: 'Participation in HackIndia is free. Cash prizes are disbursed within 14 business days via bank transfer or crypto wallet.' }
];

app.post('/api/rag/query', async (req, res) => {
  const { question } = req.body;
  if (!question) return res.status(400).json({ error: 'Question required' });

  const query = question.toLowerCase();
  const matchedChunks = sampleDocuments.filter(doc => 
    doc.content.toLowerCase().split(' ').some(w => w.length > 3 && query.includes(w))
  );

  if (matchedChunks.length === 0) {
    return res.json({
      grounded: false,
      answer: "I cannot answer this based on the provided documents.",
      citations: []
    });
  }

  res.json({
    grounded: true,
    answer: `Based on verified policy documents: ${matchedChunks[0].content}`,
    citations: matchedChunks.map(c => ({ id: c.id, title: c.title }))
  });
});

// ================= 4. SAFE TOOL-CALLING AGENT (WITH BUDGETS & APPROVAL GATES) =================
const availableTools = {
  search_events: {
    name: 'search_events',
    description: 'Searches open campus events and schedules (Read-only safe operation)',
    requiresApproval: false,
    execute: async (args) => {
      return { events: ['HackIndia AI Regional - 10:00 AM', 'Web3 Builder Meetup - 2:00 PM'] };
    }
  },
  create_invoice_draft: {
    name: 'create_invoice_draft',
    description: 'Creates a draft invoice for an event (Mutating action requiring approval gate)',
    requiresApproval: true,
    execute: async (args) => {
      return { status: 'draft_created', invoiceId: `INV-${Date.now()}`, amount: args.amount || 0 };
    }
  }
};

app.post('/api/agent/run', authMiddleware, async (req, res) => {
  const { goal, approvedAction } = req.body;
  const MAX_TURNS = 5;
  const MAX_FAILURES = 3;
  let turns = 0;
  let failures = 0;

  const history = [];

  while (turns < MAX_TURNS) {
    turns++;
    if (failures >= MAX_FAILURES) {
      return res.status(429).json({ stopReason: 'too_many_failures', turns, history });
    }

    if (goal && goal.includes('invoice')) {
      const tool = availableTools.create_invoice_draft;
      if (tool.requiresApproval && !approvedAction) {
        return res.json({
          status: 'approval_required',
          tool: tool.name,
          warning: 'Human in the loop approval required before creating invoices.',
          stopReason: 'human_gate'
        });
      }
      const result = await tool.execute({ amount: 500 });
      history.push({ turn: turns, tool: tool.name, result });
      return res.json({ status: 'completed', stopReason: 'goal_achieved', turns, history });
    } else {
      const tool = availableTools.search_events;
      const result = await tool.execute({});
      history.push({ turn: turns, tool: tool.name, result });
      return res.json({ status: 'completed', stopReason: 'goal_achieved', turns, history });
    }
  }

  res.json({ stopReason: 'max_turns', turns, history });
});

const PORT = process.env.PORT || 3000;
if (process.env.NODE_ENV !== 'test') {
  app.listen(PORT, () => console.log(`Server running on port ${PORT}`));
}

module.exports = app;
