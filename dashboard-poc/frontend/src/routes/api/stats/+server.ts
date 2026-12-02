import { json } from '@sveltejs/kit';
import type { RequestHandler } from './$types';

// Server-side only: keeps the Pinot broker URL and raw SQL off the client,
// and sidesteps CORS entirely.
const PINOT_BROKER_URL = 'http://localhost:8099/query/sql';

async function runQuery(sql: string, useMultiStageEngine = false): Promise<Record<string, unknown>[]> {
	const res = await fetch(PINOT_BROKER_URL, {
		method: 'POST',
		headers: { 'Content-Type': 'application/json' },
		body: JSON.stringify({
			sql,
			...(useMultiStageEngine ? { queryOptions: 'useMultistageEngine=true' } : {})
		})
	});

	if (!res.ok) {
		throw new Error(`Pinot broker HTTP ${res.status}: ${await res.text()}`);
	}

	const body = await res.json();
	if (body.exceptions?.length) {
		throw new Error(`Pinot query exception: ${JSON.stringify(body.exceptions)}`);
	}

	const columns: string[] = body.resultTable?.dataSchema?.columnNames ?? [];
	const rows: unknown[][] = body.resultTable?.rows ?? [];
	return rows.map((row) => Object.fromEntries(columns.map((col, i) => [col, row[i]])));
}

export const GET: RequestHandler = async () => {
	const fiveMinutesAgo = Date.now() - 5 * 60 * 1000;
	// Every query against `orders` carries a time bound. Without one, a GROUP
	// BY or ORDER BY against this table scans its *entire* retention window
	// (3 days) on every 2-second poll -- exactly the "unbounded ad-hoc query"
	// OOM/GC-pressure pattern Uber's engineering blog flagged in production.
	const oneDayAgo = Date.now() - 24 * 60 * 60 * 1000;
	const oneHourAgo = Date.now() - 60 * 60 * 1000;

	try {
		const [statusCounts, revenueByRegionCategory, recentOrders] = await Promise.all([
			// Single-table aggregate straight off the upsert table -- current status
			// of orders from the last 24h, counted live. Bounded on purpose.
			runQuery(
				`SELECT status, COUNT(*) AS cnt, SUM(quantity) AS qty FROM orders
				 WHERE event_ts > ${oneDayAgo} GROUP BY status`
			),

			// The stream + static join: enrich the fast-moving order stream with
			// the slow-changing customer/product dimension tables, at query time.
			runQuery(
				`SELECT c.region AS region, p.category AS category, SUM(o.quantity * p.unit_price) AS revenue
				 FROM orders AS o
				 JOIN customers AS c ON o.customer_id = c.customer_id
				 JOIN products AS p ON o.product_id = p.product_id
				 WHERE o.event_ts > ${fiveMinutesAgo}
				 GROUP BY c.region, p.category
				 ORDER BY revenue DESC`,
				true
			),

			// Most recently updated orders -- demonstrates upsert: each order_id
			// appears exactly once, showing its *current* status, not every event
			// it ever received. Bounded to the last hour so this can't degrade
			// into a full-table scan as the table grows.
			runQuery(
				`SELECT order_id, customer_id, product_id, status, quantity, event_ts
				 FROM orders WHERE event_ts > ${oneHourAgo} ORDER BY event_ts DESC LIMIT 20`
			)
		]);

		return json({ statusCounts, revenueByRegionCategory, recentOrders, fetchedAt: Date.now() });
	} catch (err) {
		return json({ error: err instanceof Error ? err.message : String(err) }, { status: 502 });
	}
};
