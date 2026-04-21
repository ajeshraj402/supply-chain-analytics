-- ================================================================
-- FILE    : analytical_queries.sql
-- PROJECT : Supply Chain & Inventory Intelligence
-- DESC    : 22 queries covering inventory health, supplier
--           performance, demand analytics, cost impact, and
--           forecasting signals. Every query maps to a real
--           business KPI used in supply chain operations.
-- ================================================================


-- ── INVENTORY & STOCKOUT ─────────────────────────────────────────

-- 1. Current inventory health dashboard — by stock status
--    KPI: % of SKUs in each health bucket across all warehouses
SELECT
    stock_status,
    COUNT(*)                                               AS sku_warehouse_combos,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2)   AS pct_of_total
FROM vw_inventory_position
GROUP BY stock_status
ORDER BY
    CASE stock_status
        WHEN 'Stockout'     THEN 1
        WHEN 'Reorder Now'  THEN 2
        WHEN 'Low Stock'    THEN 3
        ELSE 4
    END;


-- 2. Products at critical stockout risk — actionable reorder list
--    KPI: Stockout Risk Score, Days of Supply, Recommended Reorder Qty
SELECT
    r.product_id,
    p.product_name,
    p.sku,
    r.warehouse_id,
    r.available_stock,
    r.avg_daily_units,
    r.days_of_supply,
    r.risk_score,
    r.risk_level,
    p.reorder_qty                          AS recommended_order_qty,
    ROUND(p.reorder_qty * p.unit_cost, 2)  AS estimated_po_value_usd
FROM vw_stockout_risk r
JOIN products p ON r.product_id = p.product_id
WHERE r.risk_level IN ('Critical','High')
ORDER BY r.risk_score DESC, r.days_of_supply ASC;


-- 3. Warehouse-level inventory utilization
--    KPI: How full is each warehouse as a % of capacity?
SELECT
    w.warehouse_id,
    w.warehouse_name,
    w.capacity_units,
    SUM(i.quantity_on_hand)                                        AS total_units_stored,
    ROUND(SUM(i.quantity_on_hand) * 100.0 / w.capacity_units, 2)  AS utilization_pct,
    CASE
        WHEN SUM(i.quantity_on_hand) * 1.0 / w.capacity_units > 0.9 THEN 'Over Capacity Risk'
        WHEN SUM(i.quantity_on_hand) * 1.0 / w.capacity_units > 0.7 THEN 'High Utilization'
        WHEN SUM(i.quantity_on_hand) * 1.0 / w.capacity_units > 0.4 THEN 'Normal'
        ELSE 'Under-utilized'
    END AS utilization_band
FROM warehouses w
JOIN inventory_snapshots i ON w.warehouse_id = i.warehouse_id
WHERE i.snapshot_date = (SELECT MAX(snapshot_date) FROM inventory_snapshots)
GROUP BY w.warehouse_id, w.warehouse_name, w.capacity_units
ORDER BY utilization_pct DESC;


-- 4. Dead stock — products with zero demand in last 60 days
--    KPI: Identifies slow-moving inventory tying up working capital
SELECT
    p.product_id,
    p.product_name,
    p.sku,
    c.category_name,
    SUM(i.quantity_on_hand)                    AS total_on_hand,
    ROUND(SUM(i.quantity_on_hand) * p.unit_cost, 2) AS capital_locked_usd
FROM products p
JOIN categories c ON p.category_id = c.category_id
JOIN inventory_snapshots i ON p.product_id = i.product_id
WHERE i.snapshot_date = (SELECT MAX(snapshot_date) FROM inventory_snapshots)
  AND p.product_id NOT IN (
      SELECT DISTINCT product_id
      FROM demand_records
      WHERE demand_date >= CURRENT_DATE - INTERVAL '60 days'
        AND units_demanded > 0
  )
GROUP BY p.product_id, p.product_name, p.sku, c.category_name, p.unit_cost
HAVING SUM(i.quantity_on_hand) > 0
ORDER BY capital_locked_usd DESC;


-- ── SUPPLIER PERFORMANCE ─────────────────────────────────────────

-- 5. Full supplier scorecard — ranked by composite performance
--    KPI: On-time delivery %, fill rate %, defect rate %, total spend
SELECT
    supplier_id,
    supplier_name,
    country,
    lead_time_days,
    reliability_score,
    total_pos,
    on_time_delivery_pct,
    fill_rate_pct,
    defect_rate_pct,
    total_spend,
    -- Composite score: higher is better
    ROUND(
        (COALESCE(on_time_delivery_pct, 0) * 0.40) +
        (COALESCE(fill_rate_pct,        0) * 0.35) +
        ((100 - COALESCE(defect_rate_pct, 0)) * 0.25),
    2) AS composite_score,
    RANK() OVER (ORDER BY
        (COALESCE(on_time_delivery_pct, 0) * 0.40) +
        (COALESCE(fill_rate_pct,        0) * 0.35) +
        ((100 - COALESCE(defect_rate_pct, 0)) * 0.25)
    DESC) AS performance_rank
FROM vw_supplier_scorecard
WHERE total_pos > 0
ORDER BY performance_rank;


-- 6. Late delivery trend by supplier — quarterly breakdown
--    KPI: Is a supplier getting worse or improving over time?
WITH quarterly_po AS (
    SELECT
        supplier_id,
        DATE_TRUNC('quarter', order_date)::DATE  AS quarter,
        COUNT(*)                                  AS total_orders,
        COUNT(*) FILTER (WHERE actual_date > expected_date) AS late_orders,
        ROUND(AVG(GREATEST(actual_date - expected_date, 0)), 1) AS avg_delay_days
    FROM purchase_orders
    WHERE po_status = 'Received'
    GROUP BY supplier_id, DATE_TRUNC('quarter', order_date)::DATE
)
SELECT
    s.supplier_name,
    q.quarter,
    q.total_orders,
    q.late_orders,
    ROUND(q.late_orders * 100.0 / NULLIF(q.total_orders, 0), 2) AS late_pct,
    q.avg_delay_days
FROM quarterly_po q
JOIN suppliers s ON q.supplier_id = s.supplier_id
ORDER BY s.supplier_name, q.quarter;


-- 7. Supplier spend concentration — procurement risk
--    KPI: What % of total spend goes to top 3 suppliers? (concentration risk)
WITH supplier_spend AS (
    SELECT
        supplier_id,
        SUM(quantity_ordered * unit_cost) AS spend
    FROM purchase_orders
    WHERE po_status != 'Cancelled'
    GROUP BY supplier_id
),
ranked AS (
    SELECT
        s.supplier_name,
        ss.spend,
        ROUND(ss.spend * 100.0 / SUM(ss.spend) OVER (), 2) AS spend_share_pct,
        RANK() OVER (ORDER BY ss.spend DESC)                AS spend_rank
    FROM supplier_spend ss
    JOIN suppliers s ON ss.supplier_id = s.supplier_id
)
SELECT
    supplier_name,
    ROUND(spend, 2)  AS total_spend_usd,
    spend_share_pct,
    spend_rank,
    SUM(spend_share_pct) OVER (ORDER BY spend_rank) AS cumulative_spend_pct
FROM ranked
ORDER BY spend_rank;


-- 8. Defect-adjusted cost per unit received — true cost of quality
--    KPI: Accounts for defective units that must be scrapped/returned
SELECT
    p.supplier_id,
    s.supplier_name,
    COUNT(po.po_id)                                                 AS total_pos,
    SUM(po.quantity_received)                                       AS units_received,
    SUM(po.defect_qty)                                              AS total_defects,
    ROUND(SUM(po.defect_qty) * 100.0
        / NULLIF(SUM(po.quantity_received), 0), 2)                 AS defect_rate_pct,
    ROUND(SUM(po.quantity_ordered * po.unit_cost)
        / NULLIF(SUM(po.quantity_received - po.defect_qty), 0), 2) AS true_cost_per_good_unit
FROM purchase_orders po
JOIN products p  ON po.product_id  = p.product_id
JOIN suppliers s ON po.supplier_id = s.supplier_id
WHERE po.po_status = 'Received'
GROUP BY p.supplier_id, s.supplier_name
HAVING SUM(po.quantity_received) > 0
ORDER BY true_cost_per_good_unit DESC;


-- ── DEMAND ANALYTICS ─────────────────────────────────────────────

-- 9. Monthly demand vs fulfillment — revenue leakage from stockouts
--    KPI: Lost revenue USD from unfulfilled demand
SELECT
    month,
    SUM(total_demanded)      AS units_demanded,
    SUM(total_fulfilled)     AS units_fulfilled,
    ROUND(AVG(fulfillment_rate_pct), 2) AS avg_fulfillment_pct,
    SUM(lost_sales_units)    AS total_lost_units,
    SUM(lost_revenue_usd)    AS total_lost_revenue_usd
FROM vw_demand_fulfillment
GROUP BY month
ORDER BY month;


-- 10. Demand by channel — which channel drives the most volume?
SELECT
    channel,
    SUM(units_demanded)                                              AS total_demanded,
    SUM(units_fulfilled)                                             AS total_fulfilled,
    ROUND(SUM(units_fulfilled) * 100.0
        / NULLIF(SUM(units_demanded), 0), 2)                       AS fill_rate_pct,
    ROUND(SUM(units_demanded - units_fulfilled) * 100.0
        / NULLIF(SUM(units_demanded), 0), 2)                       AS lost_demand_pct
FROM demand_records
GROUP BY channel
ORDER BY total_demanded DESC;


-- 11. Top 10 products by lost revenue (demand - fulfillment gap)
--    KPI: Highest opportunity cost from inventory gaps
SELECT
    product_id,
    product_name,
    SUM(lost_sales_units)   AS total_lost_units,
    SUM(lost_revenue_usd)   AS total_lost_revenue_usd,
    ROUND(AVG(fulfillment_rate_pct), 2) AS avg_fill_rate_pct
FROM vw_demand_fulfillment
GROUP BY product_id, product_name
ORDER BY total_lost_revenue_usd DESC
LIMIT 10;


-- 12. Demand seasonality index — week-over-week demand pattern
--    KPI: Detect peaks and troughs for proactive inventory planning
WITH weekly_demand AS (
    SELECT
        DATE_TRUNC('week', demand_date)::DATE  AS week_start,
        SUM(units_demanded)                    AS weekly_units
    FROM demand_records
    GROUP BY DATE_TRUNC('week', demand_date)::DATE
),
with_avg AS (
    SELECT
        week_start,
        weekly_units,
        ROUND(AVG(weekly_units) OVER (), 0)  AS overall_avg
    FROM weekly_demand
)
SELECT
    week_start,
    weekly_units,
    overall_avg,
    ROUND(weekly_units * 100.0 / NULLIF(overall_avg, 0), 1) AS seasonality_index,
    ROUND(weekly_units - LAG(weekly_units) OVER (ORDER BY week_start), 0) AS wow_change
FROM with_avg
ORDER BY week_start;


-- ── PURCHASE ORDER & LEAD TIME ────────────────────────────────────

-- 13. Open PO value — committed spend not yet received
--    KPI: Cash flow exposure from in-flight purchase orders
SELECT
    s.supplier_name,
    po.warehouse_id,
    COUNT(po.po_id)                                      AS open_pos,
    SUM(po.quantity_ordered * po.unit_cost)              AS committed_spend_usd,
    MIN(po.expected_date)                                AS earliest_expected,
    MAX(po.expected_date)                                AS latest_expected
FROM purchase_orders po
JOIN suppliers s ON po.supplier_id = s.supplier_id
WHERE po.po_status IN ('Confirmed','Shipped')
GROUP BY s.supplier_name, po.warehouse_id
ORDER BY committed_spend_usd DESC;


-- 14. Lead time variance by supplier — reliability signal
--    KPI: Std deviation of actual vs expected delivery — consistency matters
SELECT
    s.supplier_name,
    COUNT(po.po_id)                                          AS completed_pos,
    ROUND(AVG(po.actual_date - po.expected_date), 1)        AS avg_delay_days,
    ROUND(STDDEV(po.actual_date - po.expected_date), 1)     AS delay_stddev,
    MIN(po.actual_date - po.expected_date)                  AS best_case_days,
    MAX(po.actual_date - po.expected_date)                  AS worst_case_days
FROM purchase_orders po
JOIN suppliers s ON po.supplier_id = s.supplier_id
WHERE po.po_status = 'Received'
  AND po.actual_date IS NOT NULL
GROUP BY s.supplier_name
HAVING COUNT(po.po_id) >= 5
ORDER BY delay_stddev DESC;


-- 15. CTE: Purchase orders that arrived late AND had defects (double failure)
--    KPI: Identifies systemic quality + reliability problems per supplier
WITH late_and_defective AS (
    SELECT
        po.supplier_id,
        po.po_id,
        po.product_id,
        po.actual_date - po.expected_date  AS days_late,
        po.defect_qty,
        po.quantity_received,
        ROUND(po.defect_qty * 100.0 / NULLIF(po.quantity_received, 0), 2) AS defect_pct
    FROM purchase_orders po
    WHERE po.po_status       = 'Received'
      AND po.actual_date     > po.expected_date
      AND po.defect_qty      > 0
)
SELECT
    s.supplier_name,
    COUNT(ld.po_id)             AS double_failure_pos,
    ROUND(AVG(ld.days_late), 1) AS avg_days_late,
    ROUND(AVG(ld.defect_pct), 2) AS avg_defect_pct,
    SUM(ld.defect_qty)          AS total_defective_units
FROM late_and_defective ld
JOIN suppliers s ON ld.supplier_id = s.supplier_id
GROUP BY s.supplier_name
ORDER BY double_failure_pos DESC;


-- ── SHIPMENT & LOGISTICS ─────────────────────────────────────────

-- 16. Carrier performance — delay rate and average delay by carrier
SELECT
    carrier,
    COUNT(*)                                                     AS total_shipments,
    COUNT(*) FILTER (WHERE shipment_status = 'Delayed')         AS delayed_shipments,
    COUNT(*) FILTER (WHERE shipment_status = 'Lost')            AS lost_shipments,
    ROUND(COUNT(*) FILTER (WHERE shipment_status = 'Delayed')
        * 100.0 / NULLIF(COUNT(*), 0), 2)                      AS delay_rate_pct,
    ROUND(AVG(delay_days), 1)                                   AS avg_delay_days,
    MAX(delay_days)                                              AS max_delay_days
FROM shipments
GROUP BY carrier
ORDER BY delay_rate_pct DESC;


-- ── ADVANCED ANALYTICS ────────────────────────────────────────────

-- 17. Window function: Rolling 4-week average demand per product
--     KPI: Smoothed demand signal for reorder planning
WITH weekly_product_demand AS (
    SELECT
        product_id,
        DATE_TRUNC('week', demand_date)::DATE  AS week_start,
        SUM(units_demanded)                    AS weekly_units
    FROM demand_records
    GROUP BY product_id, DATE_TRUNC('week', demand_date)::DATE
)
SELECT
    product_id,
    week_start,
    weekly_units,
    ROUND(AVG(weekly_units) OVER (
        PARTITION BY product_id
        ORDER BY week_start
        ROWS BETWEEN 3 PRECEDING AND CURRENT ROW
    ), 1) AS rolling_4wk_avg
FROM weekly_product_demand
ORDER BY product_id, week_start;


-- 18. Inventory turnover ratio by category
--     KPI: How many times inventory is "sold" per year — higher = more efficient
WITH category_demand AS (
    SELECT
        p.category_id,
        SUM(d.units_fulfilled * p.unit_cost) AS cogs_proxy
    FROM demand_records d
    JOIN products p ON d.product_id = p.product_id
    GROUP BY p.category_id
),
category_inventory AS (
    SELECT
        p.category_id,
        ROUND(AVG(i.quantity_on_hand * p.unit_cost), 2) AS avg_inventory_value
    FROM inventory_snapshots i
    JOIN products p ON i.product_id = p.product_id
    GROUP BY p.category_id
)
SELECT
    c.category_name,
    ROUND(cd.cogs_proxy, 2)         AS annual_cogs_proxy_usd,
    ci.avg_inventory_value          AS avg_inventory_usd,
    ROUND(cd.cogs_proxy
        / NULLIF(ci.avg_inventory_value, 0), 2) AS inventory_turnover_ratio
FROM category_demand    cd
JOIN category_inventory ci ON cd.category_id = ci.category_id
JOIN categories         c  ON cd.category_id = c.category_id
ORDER BY inventory_turnover_ratio DESC;


-- 19. INTERSECT: Products that have BOTH high stockout risk AND open purchase orders
--     KPI: Where are we already acting vs where are we exposed with no action?
SELECT DISTINCT product_id, 'High Risk + PO Open' AS situation
FROM vw_stockout_risk
WHERE risk_level IN ('Critical','High')

INTERSECT

SELECT DISTINCT product_id, 'High Risk + PO Open'
FROM purchase_orders
WHERE po_status IN ('Confirmed','Shipped')

UNION

SELECT DISTINCT r.product_id, 'High Risk — NO Open PO'
FROM vw_stockout_risk r
WHERE r.risk_level IN ('Critical','High')
  AND r.product_id NOT IN (
      SELECT DISTINCT product_id
      FROM purchase_orders
      WHERE po_status IN ('Confirmed','Shipped')
  )
ORDER BY situation DESC, product_id;


-- 20. Spend efficiency: planned vs actual spend variance per supplier
--     KPI: Are we getting what we paid for?
SELECT
    s.supplier_name,
    SUM(po.quantity_ordered * po.unit_cost)                            AS planned_spend,
    SUM(po.quantity_received * po.unit_cost)                           AS actual_spend,
    SUM((po.quantity_ordered - COALESCE(po.quantity_received,0))
        * po.unit_cost)                                                AS unfulfilled_value,
    ROUND(
        SUM((po.quantity_ordered - COALESCE(po.quantity_received,0))
            * po.unit_cost)
        * 100.0 / NULLIF(SUM(po.quantity_ordered * po.unit_cost), 0),
    2)                                                                 AS shortfall_pct
FROM purchase_orders po
JOIN suppliers s ON po.supplier_id = s.supplier_id
WHERE po.po_status = 'Received'
GROUP BY s.supplier_name
ORDER BY shortfall_pct DESC;


-- 21. Full supply chain risk matrix — combined view
--     KPI: Executive-level summary — which product/warehouse combos need attention NOW?
SELECT
    r.product_id,
    p.product_name,
    c.category_name,
    r.warehouse_id,
    r.risk_score,
    r.risk_level,
    r.days_of_supply,
    sc.on_time_delivery_pct    AS supplier_otd_pct,
    sc.defect_rate_pct         AS supplier_defect_pct,
    CASE
        WHEN r.risk_level = 'Critical' AND sc.on_time_delivery_pct < 70 THEN 'ESCALATE'
        WHEN r.risk_level IN ('Critical','High')                         THEN 'Urgent Action'
        WHEN r.risk_level = 'Medium'   AND sc.defect_rate_pct > 5       THEN 'Monitor Closely'
        ELSE 'Normal'
    END AS recommended_action
FROM vw_stockout_risk r
JOIN products          p  ON r.product_id      = p.product_id
JOIN categories        c  ON p.category_id     = c.category_id
JOIN vw_supplier_scorecard sc ON p.supplier_id = sc.supplier_id
WHERE r.risk_level IN ('Critical','High','Medium')
ORDER BY r.risk_score DESC
LIMIT 50;


-- 22. Year-over-year demand growth by category
--     KPI: Which categories are growing vs declining?
WITH yearly_demand AS (
    SELECT
        p.category_id,
        EXTRACT(YEAR FROM d.demand_date)::INT  AS yr,
        SUM(d.units_demanded)                  AS total_units
    FROM demand_records d
    JOIN products p ON d.product_id = p.product_id
    GROUP BY p.category_id, EXTRACT(YEAR FROM d.demand_date)::INT
)
SELECT
    c.category_name,
    curr.yr,
    curr.total_units                                        AS current_units,
    prev.total_units                                        AS prev_year_units,
    ROUND((curr.total_units - prev.total_units)
        * 100.0 / NULLIF(prev.total_units, 0), 2)         AS yoy_growth_pct
FROM yearly_demand curr
LEFT JOIN yearly_demand prev
       ON curr.category_id = prev.category_id
      AND curr.yr          = prev.yr + 1
JOIN categories c ON curr.category_id = c.category_id
WHERE prev.total_units IS NOT NULL
ORDER BY c.category_name, curr.yr;