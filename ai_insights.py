"""
ai_insights.py
==============
AI insight generator for Supply Chain & Inventory Intelligence.
Supports two modes:

  --mode ollama     → uses local Ollama (free, no API key)
  --mode anthropic  → uses Anthropic Claude API (needs ANTHROPIC_API_KEY)

Usage:
    python ai_insights.py --mode ollama --model llama3.2
    python ai_insights.py --mode anthropic

Setup:
    pip install anthropic ollama psycopg2-binary pandas faker
"""

import argparse
import json
import datetime
import os
import sys

# ── ARGUMENT PARSING ─────────────────────────────────────────────
parser = argparse.ArgumentParser(description="Supply Chain AI Insight Generator")
parser.add_argument("--mode",  choices=["ollama","anthropic"], default="ollama",
                    help="Which LLM backend to use (default: ollama)")
parser.add_argument("--model", default=None,
                    help="Model name override. Defaults: ollama=llama3.2, anthropic=claude-sonnet-4-20250514")
parser.add_argument("--db-url", default=None,
                    help="PostgreSQL connection string (optional). If not set, uses mock data.")
args = parser.parse_args()

# ── MODEL DEFAULTS ────────────────────────────────────────────────
if args.model:
    MODEL = args.model
elif args.mode == "anthropic":
    MODEL = "claude-sonnet-4-20250514"
else:
    MODEL = "llama3.2"

MODE = args.mode

# ── CLIENT SETUP ─────────────────────────────────────────────────
if MODE == "anthropic":
    api_key = os.environ.get("ANTHROPIC_API_KEY")
    if not api_key:
        print("ERROR: Set ANTHROPIC_API_KEY environment variable first.")
        print("       export ANTHROPIC_API_KEY=sk-ant-...")
        sys.exit(1)
    import anthropic
    client = anthropic.Anthropic(api_key=api_key)
    print(f"  Mode  : Anthropic API")
else:
    try:
        import ollama as ollama_client
    except ImportError:
        print("ERROR: Run: pip install ollama")
        sys.exit(1)
    print(f"  Mode  : Ollama (local)")

print(f"  Model : {MODEL}")

# ── MOCK DATA ─────────────────────────────────────────────────────
# In production, replace these with live DB queries:
#
#   import psycopg2, pandas as pd
#   conn = psycopg2.connect(args.db_url or "postgresql://postgres:postgres@localhost:5432/supply_chain")
#   suppliers = pd.read_sql("SELECT * FROM vw_supplier_scorecard WHERE total_pos > 0", conn).to_dict("records")
#   at_risk   = pd.read_sql("SELECT * FROM vw_stockout_risk WHERE risk_level IN ('Critical','High') LIMIT 10", conn).to_dict("records")

MOCK_SUPPLIERS = [
    {
        "supplier_id":          "SUP0003",
        "supplier_name":        "Nexgen Components Ltd",
        "country":              "China",
        "lead_time_days":       28,
        "total_pos":            47,
        "on_time_delivery_pct": 61.2,
        "fill_rate_pct":        88.4,
        "defect_rate_pct":      6.8,
        "avg_delay_days":       4.3,
        "total_spend":          412800.00,
    },
    {
        "supplier_id":          "SUP0011",
        "supplier_name":        "Apex Industrial Supply",
        "country":              "USA",
        "lead_time_days":       7,
        "total_pos":            83,
        "on_time_delivery_pct": 95.1,
        "fill_rate_pct":        98.2,
        "defect_rate_pct":      0.4,
        "avg_delay_days":       0.3,
        "total_spend":          891500.00,
    },
    {
        "supplier_id":          "SUP0017",
        "supplier_name":        "GreenPath Pharma Goods",
        "country":              "India",
        "lead_time_days":       35,
        "total_pos":            29,
        "on_time_delivery_pct": 72.4,
        "fill_rate_pct":        91.0,
        "defect_rate_pct":      2.1,
        "avg_delay_days":       2.8,
        "total_spend":          278300.00,
    },
]

MOCK_AT_RISK = [
    {
        "product_id":      "PROD0024",
        "product_name":    "Meridian Glucose Meter",
        "category":        "Medical Devices",
        "warehouse_id":    "WH002",
        "available_stock": 12,
        "avg_daily_units": 18.4,
        "days_of_supply":  0.65,
        "risk_score":      100,
        "risk_level":      "Critical",
        "reorder_qty":     300,
    },
    {
        "product_id":      "PROD0051",
        "product_name":    "XR3 Ethernet Switch",
        "category":        "Networking",
        "warehouse_id":    "WH005",
        "available_stock": 38,
        "avg_daily_units": 9.1,
        "days_of_supply":  4.2,
        "risk_score":      90,
        "risk_level":      "Critical",
        "reorder_qty":     200,
    },
    {
        "product_id":      "PROD0008",
        "product_name":    "Fleece Jacket (Unisex XL)",
        "category":        "Apparel",
        "warehouse_id":    "WH008",
        "available_stock": 74,
        "avg_daily_units": 11.2,
        "days_of_supply":  6.6,
        "risk_score":      70,
        "risk_level":      "High",
        "reorder_qty":     400,
    },
]

# ── PROMPT BUILDERS ───────────────────────────────────────────────

SYSTEM_PROMPT = (
    "You are a senior supply chain analyst. You respond ONLY with valid JSON — "
    "no markdown, no explanation, no preamble. The JSON must have exactly three keys: "
    "insight_summary (string), recommended_action (string), severity (one of: Low, Medium, High, Critical)."
)

def supplier_prompt(m):
    return f"""Analyze this supplier's performance metrics and return a JSON insight.

Supplier: {m['supplier_name']} ({m['country']})
Lead Time: {m['lead_time_days']} days
Total POs: {m['total_pos']}
On-Time Delivery: {m['on_time_delivery_pct']}%
Fill Rate: {m['fill_rate_pct']}%
Defect Rate: {m['defect_rate_pct']}%
Avg Delay: {m['avg_delay_days']} days
Total Spend: ${m['total_spend']:,.0f}

Return ONLY this JSON (no markdown):
{{"insight_summary": "2-3 sentence analysis", "recommended_action": "one specific action", "severity": "Low|Medium|High|Critical"}}"""


def product_prompt(m):
    return f"""Analyze this inventory risk situation and return a JSON insight.

Product: {m['product_name']} (ID: {m['product_id']})
Category: {m['category']} | Warehouse: {m['warehouse_id']}
Available Stock: {m['available_stock']} units
Avg Daily Demand: {m['avg_daily_units']} units/day
Days of Supply Left: {m['days_of_supply']}
Risk Score: {m['risk_score']}/100 ({m['risk_level']})
Recommended Reorder Qty: {m['reorder_qty']} units

Return ONLY this JSON (no markdown):
{{"insight_summary": "2-3 sentence analysis", "recommended_action": "one specific action", "severity": "Low|Medium|High|Critical"}}"""


def overall_prompt(metrics):
    return f"""Write an executive supply chain briefing based on these aggregate metrics.

{json.dumps(metrics, indent=2)}

Return ONLY this JSON (no markdown):
{{"insight_summary": "2-3 sentence executive summary", "recommended_action": "one strategic recommendation", "severity": "Low|Medium|High|Critical"}}"""


# ── LLM CALLER ───────────────────────────────────────────────────

def call_llm(prompt_text: str) -> dict:
    """Call either Ollama or Anthropic and return parsed JSON insight."""
    raw = ""
    if MODE == "anthropic":
        resp = client.messages.create(
            model=MODEL,
            max_tokens=400,
            system=SYSTEM_PROMPT,
            messages=[{"role": "user", "content": prompt_text}]
        )
        raw = resp.content[0].text.strip()
    else:
        # Ollama Python SDK
        resp = ollama_client.chat(
            model=MODEL,
            messages=[
                {"role": "system", "content": SYSTEM_PROMPT},
                {"role": "user",   "content": prompt_text}
            ]
        )
        raw = resp["message"]["content"].strip()

    # Strip accidental markdown fences
    if raw.startswith("```"):
        lines = raw.split("\n")
        raw = "\n".join(lines[1:-1] if lines[-1] == "```" else lines[1:])

    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        # Fallback: extract JSON from response if model added extra text
        start = raw.find("{")
        end   = raw.rfind("}") + 1
        if start != -1 and end > start:
            return json.loads(raw[start:end])
        raise ValueError(f"Could not parse JSON from model response:\n{raw}")


# ── SQL BUILDER ───────────────────────────────────────────────────

def make_insert(entity_type, entity_id, metrics, insight):
    today    = datetime.date.today().isoformat()
    ctx      = json.dumps(metrics).replace("'", "''")
    summary  = insight["insight_summary"].replace("'", "''")
    action   = insight["recommended_action"].replace("'", "''")
    severity = insight.get("severity", "Medium")
    return (
        f"INSERT INTO ai_insights "
        f"(entity_type, entity_id, insight_date, metric_context, "
        f"insight_summary, recommended_action, severity, model_used) VALUES ("
        f"'{entity_type}', '{entity_id}', '{today}', "
        f"'{ctx}'::JSONB, '{summary}', '{action}', '{severity}', '{MODEL}'"
        f");"
    )


# ── MAIN ─────────────────────────────────────────────────────────

def main():
    inserts = []
    today   = datetime.date.today().isoformat()

    print("\n" + "=" * 58)
    print("  Supply Chain AI Insight Generator")
    print(f"  Date  : {today}")
    print("=" * 58)

    # Supplier insights
    print("\nGenerating supplier insights...")
    for m in MOCK_SUPPLIERS:
        try:
            insight = call_llm(supplier_prompt(m))
            inserts.append(make_insert("supplier", m["supplier_id"], m, insight))
            sev = insight.get("severity", "?")
            print(f"  [{sev:8}] {m['supplier_name']}")
            print(f"           {insight['insight_summary'][:100]}...")
            print(f"           Action: {insight['recommended_action'][:90]}")
        except Exception as e:
            print(f"  [ERROR] {m['supplier_name']}: {e}")

    # At-risk product insights
    print("\nGenerating at-risk product insights...")
    for m in MOCK_AT_RISK:
        try:
            insight = call_llm(product_prompt(m))
            inserts.append(make_insert("product", m["product_id"], m, insight))
            sev = insight.get("severity", "?")
            print(f"  [{sev:8}] {m['product_name']} ({m['warehouse_id']})")
            print(f"           {insight['insight_summary'][:100]}...")
            print(f"           Action: {insight['recommended_action'][:90]}")
        except Exception as e:
            print(f"  [ERROR] {m['product_name']}: {e}")

    # Overall summary
    print("\nGenerating overall summary...")
    overall_metrics = {
        "suppliers_evaluated":    len(MOCK_SUPPLIERS),
        "avg_on_time_pct":        round(sum(s["on_time_delivery_pct"] for s in MOCK_SUPPLIERS) / len(MOCK_SUPPLIERS), 1),
        "critical_risk_products": sum(1 for p in MOCK_AT_RISK if p["risk_level"] == "Critical"),
        "high_risk_products":     sum(1 for p in MOCK_AT_RISK if p["risk_level"] == "High"),
        "total_spend_analyzed":   sum(s["total_spend"] for s in MOCK_SUPPLIERS),
    }
    try:
        insight = call_llm(overall_prompt(overall_metrics))
        inserts.append(make_insert("overall", "GLOBAL", overall_metrics, insight))
        print(f"  [{insight.get('severity','?'):8}] GLOBAL")
        print(f"           {insight['insight_summary'][:100]}...")
        print(f"           Action: {insight['recommended_action'][:90]}")
    except Exception as e:
        print(f"  [ERROR] overall: {e}")

    # Write SQL file
    out = "ai_insights_inserts.sql"
    with open(out, "w") as f:
        f.write(f"-- AI Insights  |  Model: {MODEL}  |  Date: {today}\n\n")
        f.write("\n".join(inserts))

    print(f"\n{len(inserts)} rows written to {out}")
    print("\nTo load into your database:")
    print(f"  psql -U postgres -d supply_chain -f {out}")


if __name__ == "__main__":
    main()
