<script lang="ts">
	type StatusCount = { status: string; cnt: number; qty: number };
	type RevenueRow = { region: string; category: string; revenue: number };
	type OrderRow = {
		order_id: string;
		customer_id: number;
		product_id: number;
		status: string;
		quantity: number;
		event_ts: number;
	};

	let statusCounts = $state<StatusCount[]>([]);
	let revenueByRegionCategory = $state<RevenueRow[]>([]);
	let recentOrders = $state<OrderRow[]>([]);
	let lastUpdated = $state<number | null>(null);
	let error = $state<string | null>(null);

	function formatIST(ms: number): string {
		return new Date(ms).toLocaleTimeString('en-IN', { timeZone: 'Asia/Kolkata' }) + ' IST';
	}

	async function refresh() {
		try {
			const res = await fetch('/api/stats');
			const data = await res.json();
			if (!res.ok || data.error) throw new Error(data.error ?? `HTTP ${res.status}`);
			statusCounts = data.statusCounts;
			revenueByRegionCategory = data.revenueByRegionCategory;
			recentOrders = data.recentOrders;
			lastUpdated = data.fetchedAt;
			error = null;
		} catch (e) {
			error = e instanceof Error ? e.message : String(e);
		}
	}

	$effect(() => {
		refresh();
		const id = setInterval(refresh, 2000);
		return () => clearInterval(id);
	});
</script>

<main>
	<h1>Live Order Dashboard</h1>
	<p class="meta">
		{#if error}
			<span class="err">stats unavailable: {error}</span>
		{:else if lastUpdated}
			last updated {formatIST(lastUpdated)}
		{/if}
	</p>

	<section>
		<h2>Orders by status <small>(live, straight off the upsert table)</small></h2>
		<div class="tiles">
			{#each statusCounts as s (s.status)}
				<div class="tile">
					<div class="tile-value">{s.cnt}</div>
					<div class="tile-label">{s.status}</div>
				</div>
			{/each}
		</div>
	</section>

	<section>
		<h2>Revenue by region &times; category <small>(last 5 min -- stream joined with static dimension tables)</small></h2>
		<table>
			<thead>
				<tr><th>Region</th><th>Category</th><th>Revenue</th></tr>
			</thead>
			<tbody>
				{#each revenueByRegionCategory as r (r.region + r.category)}
					<tr>
						<td>{r.region}</td>
						<td>{r.category}</td>
						<td>{r.revenue.toFixed(2)}</td>
					</tr>
				{/each}
			</tbody>
		</table>
	</section>

	<section>
		<h2>Recent order activity <small>(one row per order_id -- current state, not event history)</small></h2>
		<table>
			<thead>
				<tr><th>Order</th><th>Customer</th><th>Product</th><th>Status</th><th>Qty</th><th>Time</th></tr>
			</thead>
			<tbody>
				{#each recentOrders as o (o.order_id)}
					<tr>
						<td>{o.order_id.slice(0, 8)}</td>
						<td>{o.customer_id}</td>
						<td>{o.product_id}</td>
						<td>{o.status}</td>
						<td>{o.quantity}</td>
						<td>{formatIST(o.event_ts)}</td>
					</tr>
				{/each}
			</tbody>
		</table>
	</section>
</main>

<style>
	main {
		max-width: 960px;
		margin: 2rem auto;
		padding: 0 1rem;
		font-family: system-ui, sans-serif;
	}
	h2 small {
		font-weight: 400;
		font-size: 0.75rem;
		color: #777;
		display: block;
	}
	.meta {
		color: #666;
		min-height: 1.2em;
	}
	.err {
		color: #b00020;
	}
	.tiles {
		display: flex;
		gap: 1rem;
		flex-wrap: wrap;
		margin-bottom: 2rem;
	}
	.tile {
		background: #f4f4f6;
		border-radius: 8px;
		padding: 1rem 1.5rem;
		text-align: center;
		min-width: 100px;
	}
	.tile-value {
		font-size: 2rem;
		font-weight: 700;
	}
	.tile-label {
		text-transform: uppercase;
		font-size: 0.75rem;
		color: #666;
	}
	table {
		width: 100%;
		border-collapse: collapse;
		margin-bottom: 2rem;
	}
	th,
	td {
		text-align: left;
		padding: 0.4rem 0.6rem;
		border-bottom: 1px solid #e0e0e0;
		font-size: 0.9rem;
	}
	th {
		color: #666;
		font-weight: 600;
	}
</style>
