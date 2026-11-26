-- Add monthly-grain dashboard views. Existing v_dash_* views are unchanged.

CREATE VIEW public.v_dash_kpis_monthly AS
WITH qualifying_orders AS NOT MATERIALIZED (
    SELECT o.order_id,
           o.customer_id,
           o.order_purchase_timestamp,
           (NULLIF(o.order_delivered_customer_date, ''::text))::timestamp with time zone AS delivered_at,
           o.order_estimated_delivery_date
    FROM public.orders o
    WHERE o.order_status <> ALL (ARRAY['canceled'::text, 'unavailable'::text])
      AND o.order_purchase_timestamp >= '2017-01-01 00:00:00+00'::timestamp with time zone
      AND o.order_purchase_timestamp < '2018-09-01 00:00:00+00'::timestamp with time zone
), revenue AS (
    SELECT (date_trunc('month', q.order_purchase_timestamp))::date AS month,
           round(sum(i.price::numeric), 2) AS total_revenue
    FROM qualifying_orders q
    JOIN public.order_items i USING (order_id)
    GROUP BY (date_trunc('month', q.order_purchase_timestamp))::date
), order_totals AS (
    SELECT (date_trunc('month', q.order_purchase_timestamp))::date AS month,
           count(*) AS total_orders
    FROM qualifying_orders q
    GROUP BY (date_trunc('month', q.order_purchase_timestamp))::date
), delivery AS (
    SELECT (date_trunc('month', q.order_purchase_timestamp))::date AS month,
           avg(((q.delivered_at <= q.order_estimated_delivery_date)::integer)::numeric) AS on_time_rate
    FROM qualifying_orders q
    WHERE q.delivered_at IS NOT NULL
      AND q.order_estimated_delivery_date IS NOT NULL
    GROUP BY (date_trunc('month', q.order_purchase_timestamp))::date
), reviews AS (
    SELECT (date_trunc('month', q.order_purchase_timestamp))::date AS month,
           avg(r.review_score::numeric) AS avg_review_score
    FROM qualifying_orders q
    JOIN public.order_reviews r USING (order_id)
    GROUP BY (date_trunc('month', q.order_purchase_timestamp))::date
), repeat_customer_counts AS (
    SELECT (date_trunc('month', q.order_purchase_timestamp))::date AS month,
           c.customer_unique_id,
           count(*) AS order_count
    FROM qualifying_orders q
    JOIN public.customers c USING (customer_id)
    WHERE c.customer_unique_id IS NOT NULL
    GROUP BY (date_trunc('month', q.order_purchase_timestamp))::date, c.customer_unique_id
), repeat_customers AS (
    SELECT month,
           count(*) FILTER (WHERE order_count >= 2)::numeric / NULLIF(count(*), 0)::numeric AS repeat_customer_rate
    FROM repeat_customer_counts
    GROUP BY month
)
SELECT ot.month,
       r.total_revenue,
       ot.total_orders,
       r.total_revenue / NULLIF(ot.total_orders, 0)::numeric AS avg_order_value,
       d.on_time_rate,
       rv.avg_review_score,
       rc.repeat_customer_rate
FROM order_totals ot
LEFT JOIN revenue r USING (month)
LEFT JOIN delivery d USING (month)
LEFT JOIN reviews rv USING (month)
LEFT JOIN repeat_customers rc USING (month);

CREATE VIEW public.v_dash_top_categories_monthly AS
WITH qualifying_orders AS (
    SELECT o.order_id, o.order_purchase_timestamp
    FROM public.orders o
    WHERE o.order_status <> ALL (ARRAY['canceled'::text, 'unavailable'::text])
      AND o.order_purchase_timestamp >= '2017-01-01 00:00:00+00'::timestamp with time zone
      AND o.order_purchase_timestamp < '2018-09-01 00:00:00+00'::timestamp with time zone
), item_categories AS (
    SELECT (date_trunc('month', q.order_purchase_timestamp))::date AS month,
           q.order_id,
           i.price::numeric AS price,
           COALESCE(NULLIF(t.product_category_name_english, ''::text),
                    NULLIF(p.product_category_name, ''::text), 'unknown'::text) AS category
    FROM qualifying_orders q
    JOIN public.order_items i USING (order_id)
    LEFT JOIN public.products p USING (product_id)
    LEFT JOIN public.product_category_name_translation t
      ON t.product_category_name = p.product_category_name
), category_totals AS (
    SELECT month, category,
           round(sum(price), 2) AS revenue,
           count(DISTINCT order_id) AS orders
    FROM item_categories
    GROUP BY month, category
), ranked AS (
    SELECT ct.month, ct.category, ct.revenue, ct.orders,
           row_number() OVER (PARTITION BY ct.month ORDER BY ct.revenue DESC, ct.category) AS rank
    FROM category_totals ct
), top_ten AS (
    SELECT month, category, revenue, orders
    FROM ranked WHERE rank <= 10
), other_revenue AS (
    SELECT ct.month,
           round(sum(ct.revenue) - COALESCE(sum(tt.revenue), 0::numeric), 2) AS revenue
    FROM category_totals ct
    LEFT JOIN top_ten tt ON tt.month = ct.month AND tt.category = ct.category
    GROUP BY ct.month
), other_orders AS (
    SELECT ic.month, count(DISTINCT ic.order_id) AS orders
    FROM item_categories ic
    WHERE NOT EXISTS (
        SELECT 1 FROM top_ten tt
        WHERE tt.month = ic.month AND tt.category = ic.category
    )
    GROUP BY ic.month
)
SELECT tt.month, tt.category, tt.revenue, tt.orders
FROM top_ten tt
UNION ALL
SELECT ore.month, 'Other'::text AS category, ore.revenue, COALESCE(oo.orders, 0::bigint) AS orders
FROM other_revenue ore
LEFT JOIN other_orders oo USING (month);

CREATE VIEW public.v_dash_revenue_by_state_monthly AS
WITH qualifying_orders AS (
    SELECT o.order_id, o.order_purchase_timestamp, c.customer_state
    FROM public.orders o
    LEFT JOIN public.customers c ON c.customer_id = o.customer_id
    WHERE o.order_status <> ALL (ARRAY['canceled'::text, 'unavailable'::text])
      AND o.order_purchase_timestamp >= '2017-01-01 00:00:00+00'::timestamp with time zone
      AND o.order_purchase_timestamp < '2018-09-01 00:00:00+00'::timestamp with time zone
), state_totals AS (
    SELECT (date_trunc('month', q.order_purchase_timestamp))::date AS month,
           q.customer_state,
           round(sum(i.price::numeric), 2) AS revenue,
           count(DISTINCT q.order_id) AS orders
    FROM qualifying_orders q
    JOIN public.order_items i USING (order_id)
    GROUP BY (date_trunc('month', q.order_purchase_timestamp))::date, q.customer_state
), ranked AS (
    SELECT st.month, st.customer_state, st.revenue, st.orders,
           row_number() OVER (PARTITION BY st.month ORDER BY st.revenue DESC) AS rank
    FROM state_totals st
)
SELECT month, customer_state, revenue, orders
FROM ranked
WHERE rank <= 10;

CREATE VIEW public.v_dash_review_by_delay_monthly AS
WITH qualifying_orders AS (
    SELECT o.order_id, o.order_purchase_timestamp,
           (NULLIF(o.order_delivered_customer_date, ''::text))::timestamp with time zone AS delivered_at,
           o.order_estimated_delivery_date
    FROM public.orders o
    WHERE o.order_status <> ALL (ARRAY['canceled'::text, 'unavailable'::text])
      AND o.order_purchase_timestamp >= '2017-01-01 00:00:00+00'::timestamp with time zone
      AND o.order_purchase_timestamp < '2018-09-01 00:00:00+00'::timestamp with time zone
), review_rows AS (
    SELECT (date_trunc('month', q.order_purchase_timestamp))::date AS month,
           q.order_id,
           r.review_score,
           CASE
             WHEN q.delivered_at IS NULL OR q.order_estimated_delivery_date IS NULL THEN NULL::text
             WHEN q.delivered_at::date < q.order_estimated_delivery_date::date THEN 'early'::text
             WHEN q.delivered_at::date = q.order_estimated_delivery_date::date THEN 'on time'::text
             WHEN q.delivered_at::date <= q.order_estimated_delivery_date::date + 3 THEN U&'1\20133 days late'::text
             WHEN q.delivered_at::date <= q.order_estimated_delivery_date::date + 7 THEN U&'4\20137 days late'::text
             ELSE '8+ days late'::text
           END AS delay_bucket
    FROM qualifying_orders q
    JOIN public.order_reviews r USING (order_id)
)
SELECT month, delay_bucket,
       avg(review_score::numeric) AS avg_review_score,
       count(DISTINCT order_id) AS orders
FROM review_rows
WHERE delay_bucket IS NOT NULL
GROUP BY month, delay_bucket;

CREATE VIEW public.v_dash_payment_mix_monthly AS
WITH qualifying_orders AS (
    SELECT o.order_id, o.order_purchase_timestamp
    FROM public.orders o
    WHERE o.order_status <> ALL (ARRAY['canceled'::text, 'unavailable'::text])
      AND o.order_purchase_timestamp >= '2017-01-01 00:00:00+00'::timestamp with time zone
      AND o.order_purchase_timestamp < '2018-09-01 00:00:00+00'::timestamp with time zone
), payment_totals AS (
    SELECT (date_trunc('month', q.order_purchase_timestamp))::date AS month,
           p.payment_type,
           sum(p.payment_value::numeric) AS payment_value,
           avg(p.payment_installments::numeric) AS avg_installments
    FROM qualifying_orders q
    JOIN public.order_payments p USING (order_id)
    GROUP BY (date_trunc('month', q.order_purchase_timestamp))::date, p.payment_type
)
SELECT month, payment_type,
       round(payment_value, 2) AS payment_value,
       payment_value / NULLIF(sum(payment_value) OVER (PARTITION BY month), 0::numeric) AS share_of_value,
       avg_installments
FROM payment_totals;

GRANT SELECT ON public.v_dash_kpis_monthly,
                public.v_dash_top_categories_monthly,
                public.v_dash_revenue_by_state_monthly,
                public.v_dash_review_by_delay_monthly,
                public.v_dash_payment_mix_monthly
TO anon, authenticated;
