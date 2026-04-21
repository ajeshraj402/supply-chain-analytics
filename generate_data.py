"""
generate_data.py
================
Generates realistic supply chain data and outputs SQL INSERT files.
Produces ~8,000+ rows across all tables.

Run:
    python generate_data.py

Outputs:
    seed_data.sql   — ready to execute against the schema
"""

import random
import csv
import os
from datetime import date, timedelta
from faker import Faker

fake = Faker()
random.seed(42)
Faker.seed(42)

# ── CONFIG ───────────────────────────────────────────────────────
START_DATE = date(2022, 1, 1)
END_DATE   = date(2024, 12, 31)
DATE_RANGE = (END_DATE - START_DATE).days

N_SUPPLIERS   = 20
N_PRODUCTS    = 80
N_WAREHOUSES  = 10
N_PO          = 1200   # purchase orders
N_DEMAND_DAYS = 90     # last 90 days of daily demand per product/warehouse sample
N_SHIPMENTS   = 1000

lines = []

def q(val):
    """Escape single quotes and wrap in SQL string literal."""
    if val is None:
        return "NULL"
    return "'" + str(val).replace("'", "''") + "'"

def rand_date(start=START_DATE, end=END_DATE):
    return start + timedelta(days=random.randint(0, (end - start).days))

# ── REGIONS ──────────────────────────────────────────────────────
regions = [
    (1, "Northeast", "USA"), (2, "Southeast", "USA"),
    (3, "Midwest",   "USA"), (4, "Southwest", "USA"),
    (5, "West",      "USA"), (6, "Northwest", "USA"),
]
lines.append("-- REGIONS")
lines.append("INSERT INTO regions (region_id, region_name, country) VALUES")
vals = [f"({r[0]}, {q(r[1])}, {q(r[2])})" for r in regions]
lines.append(",\n".join(vals) + ";")
lines.append("")

# ── CATEGORIES ───────────────────────────────────────────────────
categories = [
    (1,  "Electronics",        None),
    (2,  "Semiconductors",     "Electronics"),
    (3,  "Networking",         "Electronics"),
    (4,  "Industrial",         None),
    (5,  "Machinery Parts",    "Industrial"),
    (6,  "Safety Equipment",   "Industrial"),
    (7,  "Healthcare",         None),
    (8,  "Medical Devices",    "Healthcare"),
    (9,  "Pharmaceuticals",    "Healthcare"),
    (10, "Consumer Goods",     None),
    (11, "Apparel",            "Consumer Goods"),
    (12, "Food & Beverage",    "Consumer Goods"),
]
lines.append("-- CATEGORIES")
lines.append("INSERT INTO categories (category_id, category_name, parent_name) VALUES")
vals = [f"({c[0]}, {q(c[1])}, {q(c[2])})" for c in categories]
lines.append(",\n".join(vals) + ";")
lines.append("")

# ── SUPPLIERS ────────────────────────────────────────────────────
supplier_countries = ["USA","China","Germany","India","Vietnam","Mexico","South Korea","Japan","Brazil","Canada"]
supplier_ids = [f"SUP{str(i).zfill(4)}" for i in range(1, N_SUPPLIERS + 1)]

lines.append("-- SUPPLIERS")
lines.append("INSERT INTO suppliers (supplier_id, supplier_name, contact_email, country, lead_time_days, reliability_score, is_active) VALUES")
supplier_rows = []
for sid in supplier_ids:
    name    = fake.company()
    email   = fake.unique.company_email()
    country = random.choice(supplier_countries)
    lead    = random.randint(3, 45)
    rel     = round(random.uniform(55, 99), 2)
    active  = "TRUE" if random.random() > 0.1 else "FALSE"
    supplier_rows.append(f"({q(sid)}, {q(name)}, {q(email)}, {q(country)}, {lead}, {rel}, {active})")
lines.append(",\n".join(supplier_rows) + ";")
lines.append("")

# ── WAREHOUSES ───────────────────────────────────────────────────
wh_ids = [f"WH{str(i).zfill(3)}" for i in range(1, N_WAREHOUSES + 1)]
wh_names = [
    "Atlanta DC", "Chicago Hub", "Dallas Fulfillment",
    "Los Angeles Port", "New York Metro", "Phoenix Regional",
    "Seattle Gateway", "Miami Distribution", "Denver Crossdock", "Boston North"
]
lines.append("-- WAREHOUSES")
lines.append("INSERT INTO warehouses (warehouse_id, warehouse_name, region_id, capacity_units, manager_name) VALUES")
wh_rows = []
for i, wid in enumerate(wh_ids):
    region   = regions[i % len(regions)][0]
    capacity = random.randint(5000, 50000)
    manager  = fake.name()
    wh_rows.append(f"({q(wid)}, {q(wh_names[i])}, {region}, {capacity}, {q(manager)})")
lines.append(",\n".join(wh_rows) + ";")
lines.append("")

# ── PRODUCTS ─────────────────────────────────────────────────────
product_templates = {
    2:  ["Microcontroller Unit", "DRAM Module", "SSD Controller", "GPU Chip", "Power IC"],
    3:  ["Ethernet Switch", "WiFi Router", "Fiber Transceiver", "Network Cable", "Rack Server"],
    5:  ["Hydraulic Pump", "Bearing Set", "Conveyor Belt", "Gearbox Unit", "Pressure Valve"],
    6:  ["Hard Hat", "Safety Goggles", "Steel Toe Boots", "Hi-Vis Vest", "Gloves Pack"],
    8:  ["Blood Pressure Monitor", "Glucose Meter", "Pulse Oximeter", "ECG Machine", "Infusion Pump"],
    9:  ["Paracetamol 500mg", "Amoxicillin 250mg", "Vitamin C 1000mg", "Omega-3 Capsules", "Antacid Syrup"],
    11: ["Fleece Jacket", "Cargo Pants", "Running Shoes", "Cotton T-Shirt", "Winter Coat"],
    12: ["Protein Powder", "Energy Drink", "Granola Bar", "Oat Flour", "Coconut Oil"],
}
cat_ids = list(product_templates.keys())

product_ids = [f"PROD{str(i).zfill(4)}" for i in range(1, N_PRODUCTS + 1)]
lines.append("-- PRODUCTS")
lines.append("INSERT INTO products (product_id, product_name, sku, category_id, supplier_id, unit_cost, unit_price, reorder_point, reorder_qty, shelf_life_days, is_active) VALUES")
prod_rows = []
product_meta = {}   # product_id -> {supplier_id, category_id, unit_price, reorder_point}
for pid in product_ids:
    cat_id    = random.choice(cat_ids)
    base_name = random.choice(product_templates[cat_id])
    name      = f"{fake.company().split()[0]} {base_name}"
    sku       = f"SKU-{fake.bothify('???-####').upper()}"
    sup_id    = random.choice(supplier_ids)
    cost      = round(random.uniform(5, 800), 2)
    price     = round(cost * random.uniform(1.2, 2.5), 2)
    reorder_pt = random.randint(30, 150)
    reorder_q  = random.randint(100, 600)
    shelf      = random.choice([None, None, None, 180, 365, 730])  # mostly non-perishable
    active     = "TRUE" if random.random() > 0.05 else "FALSE"
    product_meta[pid] = {
        "supplier_id": sup_id, "category_id": cat_id,
        "unit_price": price, "reorder_point": reorder_pt
    }
    shelf_val = str(shelf) if shelf else "NULL"
    prod_rows.append(
        f"({q(pid)}, {q(name)}, {q(sku)}, {cat_id}, {q(sup_id)}, "
        f"{cost}, {price}, {reorder_pt}, {reorder_q}, {shelf_val}, {active})"
    )
lines.append(",\n".join(prod_rows) + ";")
lines.append("")

# ── INVENTORY SNAPSHOTS ──────────────────────────────────────────
# Weekly snapshots for last 12 months per product/warehouse sample
lines.append("-- INVENTORY SNAPSHOTS")
lines.append("INSERT INTO inventory_snapshots (product_id, warehouse_id, snapshot_date, quantity_on_hand, quantity_reserved, quantity_in_transit) VALUES")
inv_rows = []
snap_start = date(2024, 1, 1)
snap_end   = date(2024, 12, 31)
seen_snaps = set()
current = snap_start
while current <= snap_end:
    for pid in random.sample(product_ids, min(50, len(product_ids))):
        for wid in random.sample(wh_ids, min(3, len(wh_ids))):
            key = (pid, wid, current)
            if key in seen_snaps:
                continue
            seen_snaps.add(key)
            on_hand    = random.randint(0, 800)
            reserved   = random.randint(0, min(on_hand, 100))
            in_transit = random.randint(0, 200)
            inv_rows.append(
                f"({q(pid)}, {q(wid)}, {q(current)}, {on_hand}, {reserved}, {in_transit})"
            )
    current += timedelta(days=7)

lines.append(",\n".join(inv_rows) + ";")
lines.append(f"-- {len(inv_rows)} inventory snapshot rows")
lines.append("")

# ── PURCHASE ORDERS ──────────────────────────────────────────────
po_statuses  = ["Confirmed","Confirmed","Shipped","Received","Received","Received","Cancelled"]
po_ids = [f"PO{str(i).zfill(7)}" for i in range(1, N_PO + 1)]
lines.append("-- PURCHASE ORDERS")
lines.append("INSERT INTO purchase_orders (po_id, supplier_id, product_id, warehouse_id, order_date, expected_date, actual_date, quantity_ordered, quantity_received, unit_cost, po_status, defect_qty) VALUES")
po_rows = []
po_meta = {}   # po_id -> {supplier_id, product_id, warehouse_id}
for po_id in po_ids:
    pid     = random.choice(product_ids)
    sup_id  = product_meta[pid]["supplier_id"]
    wid     = random.choice(wh_ids)
    odate   = rand_date(date(2022, 1, 1), date(2024, 11, 1))
    lead    = random.randint(5, 60)
    exp_dt  = odate + timedelta(days=lead)
    status  = random.choice(po_statuses)
    delay   = 0
    act_dt  = "NULL"
    qty_ord = random.randint(50, 1000)
    qty_rcv = "NULL"
    defects = 0
    if status == "Received":
        delay  = random.choices([0,0,0,1,3,7,14,21], weights=[40,20,15,10,6,4,3,2])[0]
        act_dt = q(exp_dt + timedelta(days=delay))
        qty_rcv = random.randint(int(qty_ord * 0.85), qty_ord)
        defects = random.choices([0,0,0,1,2,5], weights=[60,15,10,8,5,2])[0]
    elif status in ("Shipped","Confirmed"):
        act_dt = "NULL"
        qty_rcv = "NULL"
    else:  # Cancelled
        act_dt = "NULL"
        qty_rcv = "NULL"

    cost = round(random.uniform(5, 800), 2)
    qty_rcv_val = str(qty_rcv) if qty_rcv != "NULL" else "NULL"
    po_meta[po_id] = {"supplier_id": sup_id, "product_id": pid, "warehouse_id": wid}
    po_rows.append(
        f"({q(po_id)}, {q(sup_id)}, {q(pid)}, {q(wid)}, {q(odate)}, {q(exp_dt)}, "
        f"{act_dt}, {qty_ord}, {qty_rcv_val}, {cost}, {q(status)}, {defects})"
    )
lines.append(",\n".join(po_rows) + ";")
lines.append(f"-- {len(po_rows)} purchase order rows")
lines.append("")

# ── DEMAND RECORDS ───────────────────────────────────────────────
channels = ["Retail","Online","Wholesale","B2B"]
# Daily demand for 90 days × sample of products × warehouses
demand_start = date(2024, 9, 1)
demand_end   = date(2024, 12, 31)
lines.append("-- DEMAND RECORDS")
lines.append("INSERT INTO demand_records (product_id, warehouse_id, demand_date, units_demanded, units_fulfilled, channel) VALUES")
dem_rows = []
seen_dem = set()
d = demand_start
while d <= demand_end:
    # Seasonal multiplier — Q4 boost
    seasonal = 1.4 if d.month in (11, 12) else (1.1 if d.month in (9, 10) else 1.0)
    for pid in random.sample(product_ids, 60):
        for wid in random.sample(wh_ids, 4):
            channel = random.choice(channels)
            key = (pid, wid, d, channel)
            if key in seen_dem:
                continue
            seen_dem.add(key)
            base_demand   = random.randint(5, 120)
            units_dem     = int(base_demand * seasonal * random.uniform(0.8, 1.3))
            fulfil_rate   = random.uniform(0.7, 1.0)
            units_ful     = int(units_dem * fulfil_rate)
            dem_rows.append(
                f"({q(pid)}, {q(wid)}, {q(d)}, {units_dem}, {units_ful}, {q(channel)})"
            )
    d += timedelta(days=1)

lines.append(",\n".join(dem_rows) + ";")
lines.append(f"-- {len(dem_rows)} demand record rows")
lines.append("")

# ── SHIPMENTS ────────────────────────────────────────────────────
carriers = ["FedEx","UPS","DHL","Maersk","XPO Logistics","DB Schenker","Amazon Freight"]
received_pos = [pid for pid, meta in po_meta.items()
                if any(r.startswith(f"({q(pid)}") for r in po_rows
                       if "'Received'" in r)]
# Use a simpler approach: filter po_ids that have Received status
received_po_ids = [
    po_ids[i] for i, r in enumerate(po_rows) if "'Received'" in r
][:N_SHIPMENTS]

ship_ids = [f"SH{str(i).zfill(6)}" for i in range(1, len(received_po_ids) + 1)]
lines.append("-- SHIPMENTS")
lines.append("INSERT INTO shipments (shipment_id, po_id, shipped_date, arrived_date, carrier, tracking_number, shipment_status, delay_days) VALUES")
sh_rows = []
for sid, po_id in zip(ship_ids, received_po_ids):
    shipped  = rand_date(date(2022, 6, 1), date(2024, 11, 15))
    delay    = random.choices([0,0,0,1,2,5,10], weights=[45,20,15,8,6,4,2])[0]
    arrived  = shipped + timedelta(days=random.randint(3, 30) + delay)
    carrier  = random.choice(carriers)
    tracking = fake.bothify("??##########??").upper()
    status   = "Delayed" if delay > 3 else ("Delivered" if random.random() > 0.02 else "Lost")
    arr_val  = q(arrived) if status != "Lost" else "NULL"
    sh_rows.append(
        f"({q(sid)}, {q(po_id)}, {q(shipped)}, {arr_val}, "
        f"{q(carrier)}, {q(tracking)}, {q(status)}, {delay})"
    )
lines.append(",\n".join(sh_rows) + ";")
lines.append(f"-- {len(sh_rows)} shipment rows")
lines.append("")

# ── WRITE OUTPUT ─────────────────────────────────────────────────
output = "\n".join(lines)
with open("seed_data.sql", "w") as f:
    f.write(output)

total = len(inv_rows) + len(po_rows) + len(dem_rows) + len(sh_rows) + \
        len(supplier_rows) + len(prod_rows) + len(wh_rows)
print(f"✅ seed_data.sql generated")
print(f"   Suppliers        : {len(supplier_rows)}")
print(f"   Products         : {len(prod_rows)}")
print(f"   Warehouses       : {len(wh_rows)}")
print(f"   Inventory snaps  : {len(inv_rows)}")
print(f"   Purchase orders  : {len(po_rows)}")
print(f"   Demand records   : {len(dem_rows)}")
print(f"   Shipments        : {len(sh_rows)}")
print(f"   ─────────────────────────")
print(f"   TOTAL ROWS       : {total:,}")
