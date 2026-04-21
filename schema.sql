-- ================================================================
-- PROJECT : Supply Chain & Inventory Intelligence
-- DATABASE : PostgreSQL
-- AUTHOR   : Ajesh Nadar
-- PURPOSE  : End-to-end supply chain analytics — supplier
--            performance, inventory health, demand forecasting,
--            stockout risk, and AI-generated insight summaries.
-- ================================================================

-- ── LOOKUP / DIMENSION TABLES ────────────────────────────────────

CREATE TABLE IF NOT EXISTS regions (
    region_id     SERIAL       PRIMARY KEY,
    region_name   VARCHAR(40)  NOT NULL UNIQUE,
    country       VARCHAR(40)  NOT NULL DEFAULT 'USA'
);

CREATE TABLE IF NOT EXISTS suppliers (
    supplier_id       CHAR(7)      PRIMARY KEY,
    supplier_name     VARCHAR(80)  NOT NULL,
    contact_email     VARCHAR(60)  NOT NULL UNIQUE,
    country           VARCHAR(40)  NOT NULL,
    lead_time_days    INT          NOT NULL CHECK (lead_time_days > 0),
    reliability_score NUMERIC(4,2) CHECK (reliability_score BETWEEN 0 AND 100),
    is_active         BOOLEAN      NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS categories (
    category_id   SERIAL      PRIMARY KEY,
    category_name VARCHAR(50) NOT NULL UNIQUE,
    parent_name   VARCHAR(50)
);

CREATE TABLE IF NOT EXISTS products (
    product_id        CHAR(8)       PRIMARY KEY,
    product_name      VARCHAR(100)  NOT NULL,
    sku               VARCHAR(20)   NOT NULL UNIQUE,
    category_id       INT           NOT NULL REFERENCES categories(category_id),
    supplier_id       CHAR(7)       NOT NULL REFERENCES suppliers(supplier_id),
    unit_cost         NUMERIC(10,2) NOT NULL CHECK (unit_cost > 0),
    unit_price        NUMERIC(10,2) NOT NULL CHECK (unit_price > 0),
    reorder_point     INT           NOT NULL DEFAULT 50,
    reorder_qty       INT           NOT NULL DEFAULT 200,
    shelf_life_days   INT,                        -- NULL = non-perishable
    is_active         BOOLEAN       NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS warehouses (
    warehouse_id    CHAR(6)      PRIMARY KEY,
    warehouse_name  VARCHAR(60)  NOT NULL,
    region_id       INT          NOT NULL REFERENCES regions(region_id),
    capacity_units  INT          NOT NULL CHECK (capacity_units > 0),
    manager_name    VARCHAR(60)
);

-- ── FACT / TRANSACTIONAL TABLES ──────────────────────────────────

CREATE TABLE IF NOT EXISTS inventory_snapshots (
    snapshot_id       SERIAL        PRIMARY KEY,
    product_id        CHAR(8)       NOT NULL REFERENCES products(product_id),
    warehouse_id      CHAR(6)       NOT NULL REFERENCES warehouses(warehouse_id),
    snapshot_date     DATE          NOT NULL,
    quantity_on_hand  INT           NOT NULL DEFAULT 0,
    quantity_reserved INT           NOT NULL DEFAULT 0,
    quantity_in_transit INT         NOT NULL DEFAULT 0,
    UNIQUE (product_id, warehouse_id, snapshot_date)
);

CREATE TABLE IF NOT EXISTS purchase_orders (
    po_id             CHAR(9)       PRIMARY KEY,
    supplier_id       CHAR(7)       NOT NULL REFERENCES suppliers(supplier_id),
    product_id        CHAR(8)       NOT NULL REFERENCES products(product_id),
    warehouse_id      CHAR(6)       NOT NULL REFERENCES warehouses(warehouse_id),
    order_date        DATE          NOT NULL,
    expected_date     DATE          NOT NULL,
    actual_date       DATE,
    quantity_ordered  INT           NOT NULL CHECK (quantity_ordered > 0),
    quantity_received INT           CHECK (quantity_received >= 0),
    unit_cost         NUMERIC(10,2) NOT NULL,
    po_status         VARCHAR(15)   NOT NULL CHECK (po_status IN
                        ('Draft','Confirmed','Shipped','Received','Cancelled')),
    defect_qty        INT           NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS demand_records (
    demand_id      SERIAL        PRIMARY KEY,
    product_id     CHAR(8)       NOT NULL REFERENCES products(product_id),
    warehouse_id   CHAR(6)       NOT NULL REFERENCES warehouses(warehouse_id),
    demand_date    DATE          NOT NULL,
    units_demanded INT           NOT NULL CHECK (units_demanded >= 0),
    units_fulfilled INT          NOT NULL CHECK (units_fulfilled >= 0),
    channel        VARCHAR(20)   NOT NULL CHECK (channel IN
                     ('Retail','Online','Wholesale','B2B')),
    UNIQUE (product_id, warehouse_id, demand_date, channel)
);

CREATE TABLE IF NOT EXISTS shipments (
    shipment_id       CHAR(8)      PRIMARY KEY,
    po_id             CHAR(9)      NOT NULL REFERENCES purchase_orders(po_id),
    shipped_date      DATE         NOT NULL,
    arrived_date      DATE,
    carrier           VARCHAR(40),
    tracking_number   VARCHAR(40),
    shipment_status   VARCHAR(15)  NOT NULL CHECK (shipment_status IN
                        ('In Transit','Delivered','Delayed','Lost')),
    delay_days        INT          NOT NULL DEFAULT 0
);

-- ── AI INSIGHT LAYER ─────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS ai_insights (
    insight_id      SERIAL        PRIMARY KEY,
    entity_type     VARCHAR(20)   NOT NULL CHECK (entity_type IN
                      ('supplier','product','warehouse','overall')),
    entity_id       VARCHAR(10)   NOT NULL,
    insight_date    DATE          NOT NULL DEFAULT CURRENT_DATE,
    metric_context  JSONB,                        -- raw metrics passed to LLM
    insight_summary TEXT          NOT NULL,       -- LLM-generated narrative
    recommended_action TEXT,                      -- LLM-generated recommendation
    severity        VARCHAR(10)   CHECK (severity IN ('Low','Medium','High','Critical')),
    model_used      VARCHAR(40),
    generated_at    TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

-- ── ANALYTICAL VIEWS ─────────────────────────────────────────────

-- Current inventory position per product per warehouse
CREATE OR REPLACE VIEW vw_inventory_position AS
SELECT
    i.product_id,
    p.product_name,
    p.sku,
    c.category_name,
    i.warehouse_id,
    w.warehouse_name,
    i.quantity_on_hand,
    i.quantity_reserved,
    i.quantity_in_transit,
    (i.quantity_on_hand - i.quantity_reserved) AS available_stock,
    p.reorder_point,
    p.reorder_qty,
    CASE
        WHEN (i.quantity_on_hand - i.quantity_reserved) <= 0          THEN 'Stockout'
        WHEN (i.quantity_on_hand - i.quantity_reserved) < p.reorder_point THEN 'Reorder Now'
        WHEN (i.quantity_on_hand - i.quantity_reserved) < p.reorder_point * 1.5 THEN 'Low Stock'
        ELSE 'Healthy'
    END AS stock_status,
    i.snapshot_date
FROM inventory_snapshots i
JOIN products   p ON i.product_id   = p.product_id
JOIN categories c ON p.category_id  = c.category_id
JOIN warehouses w ON i.warehouse_id = w.warehouse_id
WHERE i.snapshot_date = (
    SELECT MAX(snapshot_date) FROM inventory_snapshots
);

-- Supplier scorecard
CREATE OR REPLACE VIEW vw_supplier_scorecard AS
WITH po_stats AS (
    SELECT
        po.supplier_id,
        COUNT(*)                                                             AS total_pos,
        COUNT(*) FILTER (WHERE po.po_status = 'Received')                   AS received_pos,
        COUNT(*) FILTER (WHERE po.actual_date > po.expected_date)           AS late_deliveries,
        ROUND(AVG(NULLIF(po.actual_date - po.expected_date, 0)), 1)         AS avg_delay_days,
        SUM(po.quantity_ordered)                                             AS total_units_ordered,
        SUM(po.quantity_received)                                            AS total_units_received,
        SUM(po.defect_qty)                                                   AS total_defects,
        ROUND(SUM(po.defect_qty) * 100.0 / NULLIF(SUM(po.quantity_received),0), 2) AS defect_rate_pct,
        SUM(po.quantity_ordered * po.unit_cost)                             AS total_spend
    FROM purchase_orders po
    GROUP BY po.supplier_id
)
SELECT
    s.supplier_id,
    s.supplier_name,
    s.country,
    s.lead_time_days,
    s.reliability_score,
    ps.total_pos,
    ps.received_pos,
    ps.late_deliveries,
    ROUND(ps.late_deliveries * 100.0 / NULLIF(ps.received_pos, 0), 2) AS on_time_delivery_pct,
    ps.avg_delay_days,
    ps.total_units_ordered,
    ps.total_units_received,
    ROUND(ps.total_units_received * 100.0 / NULLIF(ps.total_units_ordered, 0), 2) AS fill_rate_pct,
    ps.defect_rate_pct,
    ps.total_spend
FROM suppliers s
LEFT JOIN po_stats ps ON s.supplier_id = ps.supplier_id;

-- Demand fulfillment rate per product
CREATE OR REPLACE VIEW vw_demand_fulfillment AS
SELECT
    d.product_id,
    p.product_name,
    d.warehouse_id,
    DATE_TRUNC('month', d.demand_date)::DATE          AS month,
    SUM(d.units_demanded)                              AS total_demanded,
    SUM(d.units_fulfilled)                             AS total_fulfilled,
    ROUND(SUM(d.units_fulfilled) * 100.0
        / NULLIF(SUM(d.units_demanded), 0), 2)        AS fulfillment_rate_pct,
    SUM(d.units_demanded - d.units_fulfilled)          AS lost_sales_units,
    ROUND(SUM((d.units_demanded - d.units_fulfilled)
        * p.unit_price), 2)                            AS lost_revenue_usd
FROM demand_records d
JOIN products p ON d.product_id = p.product_id
GROUP BY d.product_id, p.product_name, d.warehouse_id,
         DATE_TRUNC('month', d.demand_date)::DATE;

-- Stockout risk score (0–100) based on days of supply remaining
CREATE OR REPLACE VIEW vw_stockout_risk AS
WITH avg_daily_demand AS (
    SELECT
        product_id,
        warehouse_id,
        ROUND(AVG(units_demanded), 2) AS avg_daily_units
    FROM demand_records
    WHERE demand_date >= CURRENT_DATE - INTERVAL '30 days'
    GROUP BY product_id, warehouse_id
),
days_of_supply AS (
    SELECT
        i.product_id,
        i.warehouse_id,
        i.available_stock,
        add.avg_daily_units,
        CASE
            WHEN add.avg_daily_units > 0
            THEN ROUND(i.available_stock / add.avg_daily_units, 1)
            ELSE NULL
        END AS days_of_supply
    FROM vw_inventory_position i
    LEFT JOIN avg_daily_demand add
           ON i.product_id = add.product_id
          AND i.warehouse_id = add.warehouse_id
)
SELECT
    ds.product_id,
    ds.warehouse_id,
    ds.available_stock,
    ds.avg_daily_units,
    ds.days_of_supply,
    CASE
        WHEN ds.days_of_supply IS NULL  THEN 0
        WHEN ds.days_of_supply <= 0     THEN 100
        WHEN ds.days_of_supply <= 3     THEN 90
        WHEN ds.days_of_supply <= 7     THEN 70
        WHEN ds.days_of_supply <= 14    THEN 45
        WHEN ds.days_of_supply <= 30    THEN 20
        ELSE 5
    END AS risk_score,
    CASE
        WHEN ds.days_of_supply IS NULL  THEN 'Unknown'
        WHEN ds.days_of_supply <= 0     THEN 'Critical'
        WHEN ds.days_of_supply <= 7     THEN 'High'
        WHEN ds.days_of_supply <= 14    THEN 'Medium'
        ELSE 'Low'
    END AS risk_level
FROM days_of_supply ds;
