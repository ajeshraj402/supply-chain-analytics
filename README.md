# Supply Chain & Inventory Intelligence

> End-to-end supply chain analytics system with AI-generated operational insights.  
> PostgreSQL · Python · Power BI · Claude API / Ollama · 40,000+ rows


## Database Schema

![ER Diagram](screenshots/er_diagram.png)

---

## Business Problem

Supply chain failures cost companies an estimated **$1.1 trillion annually** in lost revenue. Most teams lack a centralized system connecting inventory positions, supplier behavior, demand signals, and AI recommendations. This project builds that system.

---

## What's Inside

| File | Description |
|------|-------------|
| `schema.sql` | PostgreSQL schema — 8 tables + 4 analytical views |
| `generate_data.py` | Generates 39,000+ rows of realistic synthetic data |
| `seed_data.sql` | Ready-to-load seed data |
| `analytical_queries.sql` | 22 SQL queries mapped to real business KPIs |
| `ai_insights.py` | Calls Claude API / Ollama, stores AI summaries in DB |
| `ER Diagram.png` | Full entity-relationship diagram |

---

## Database Schema

```
regions ──< warehouses ──< inventory_snapshots
                              │
suppliers ──< products >──────┤
     │            │           ├──< purchase_orders >──< shipments
     │            └──────────>└──< demand_records
     └──────────────────────────> ai_insights
```

| Table | Rows | Purpose |
|-------|------|---------|
| `suppliers` | 20 | Vendor master |
| `products` | 80 | Product catalog |
| `warehouses` | 10 | Distribution centers |
| `inventory_snapshots` | 7,950 | Weekly stock levels |
| `purchase_orders` | 1,200 | Procurement transactions |
| `demand_records` | 29,280 | Daily demand by channel |
| `shipments` | 525 | Carrier tracking |
| `ai_insights` | Dynamic | LLM-generated summaries |

### Analytical Views

| View | What It Computes |
|------|-----------------|
| `vw_inventory_position` | Stock status — Stockout / Reorder / Low / Healthy |
| `vw_supplier_scorecard` | OTD %, fill rate %, defect rate %, spend |
| `vw_demand_fulfillment` | Demand vs fulfillment — lost revenue USD |
| `vw_stockout_risk` | Risk score 0–100 and days of supply |

---

## Key Business Metrics

- **Stockout Risk Score (0–100)** — days of supply vs avg daily demand
- **Supplier Composite Score** — OTD (40%) + Fill Rate (35%) + Quality (25%)
- **True Cost Per Good Unit** — adjusts for defective units
- **Lost Revenue USD** — unfulfilled demand × unit price
- **Spend Concentration** — procurement risk via Pareto analysis
- **Lead Time Variance** — std deviation of delivery delay

---

## AI Insight Layer

Runs on **Ollama (local, free)** or **Claude API**. Generates plain-English summaries stored in `ai_insights` table with full JSONB auditability.

**Sample output for Nexgen Components (defect rate 6.8%, OTD 61.2%):**
> *"Nexgen poses dual quality and reliability risk on $412K in spend. Defect rate is 7x the acceptable threshold."*  
> **Action:** *"Initiate a SCAR and dual-source top 3 SKUs within 60 days."*

---

## How to Run

```bash
# 1. Install dependencies
pip install faker pandas psycopg2-binary anthropic ollama

# 2. Set up database
psql -U postgres -c "CREATE DATABASE supply_chain;"
psql -U postgres -d supply_chain -f schema.sql

# 3. Generate and load data
python generate_data.py
psql -U postgres -d supply_chain -f seed_data.sql

# 4. Run queries
psql -U postgres -d supply_chain -f analytical_queries.sql

# 5. Generate AI insights (local — no API key needed)
python ai_insights.py --mode ollama --model llama3.2

# 6. Or use Claude API
export ANTHROPIC_API_KEY=your_key
python ai_insights.py --mode anthropic
```

---

## Tech Stack

| Layer | Technology |
|-------|-----------|
| Database | PostgreSQL 16 |
| Data Generation | Python 3.12, Faker |
| Analytics | SQL — CTEs, window functions, views |
| Dashboard | Power BI Desktop |
| AI Layer | Claude API / Ollama |
| Volume | 39,000+ rows across 8 tables |

---

*Built by Ajesh Nadar · MS Data Science, Arizona State University
