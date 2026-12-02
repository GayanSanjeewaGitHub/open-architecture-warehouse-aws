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

	// Status is a genuine sequence (received -> ... -> delivered), not an
	// arbitrary set of categories -- so it's encoded as one hue stepped
	// light->dark (an ordinal ramp), not five unrelated categorical colors.
	// Steps/hex are the validated default sequential-blue ramp; >= step 250
	// per the documented light-mode floor.
	const STATUS_ORDER = ['received', 'picked', 'packed', 'shipped', 'delivered'];
	const STATUS_RAMP: Record<string, { bg: string; ink: 'dark' | 'light' }> = {
		received: { bg: '#86b6ef', ink: 'dark' }, // step 250
		picked: { bg: '#5598e7', ink: 'dark' }, // step 350
		packed: { bg: '#2a78d6', ink: 'light' }, // step 450 (base sequential hue)
		shipped: { bg: '#1c5cab', ink: 'light' }, // step 550
		delivered: { bg: '#104281', ink: 'light' } // step 650
	};

	let maxRevenue = $derived(Math.max(1, ...revenueByRegionCategory.map((r) => r.revenue)));
	let totalOrders = $derived(statusCounts.reduce((sum, s) => sum + s.cnt, 0));

	function formatIST(ms: number): string {
		return new Date(ms).toLocaleTimeString('en-IN', { timeZone: 'Asia/Kolkata' }) + ' IST';
	}

	function formatMoney(n: number): string {
		return n.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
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

<div class="page">
<main>
	<header class="page-head">
		<div>
			<h1>Live Order Dashboard</h1>
			<p class="subtitle">Streaming from Kafka through Pinot, polled every 2s</p>
		</div>
		<div class="status-badge" class:is-error={!!error}>
			<span class="dot" aria-hidden="true"></span>
			{#if error}
				stats unavailable
			{:else if lastUpdated}
				live &middot; {formatIST(lastUpdated)}
			{:else}
				connecting&hellip;
			{/if}
		</div>
	</header>
	{#if error}
		<p class="err">{error}</p>
	{/if}

	<section>
		<div class="section-head">
			<h2>Orders by status</h2>
			<span class="section-note">live, straight off the upsert table &middot; {totalOrders} total</span>
		</div>
		<div class="funnel" role="img" aria-label="Order status funnel from received to delivered">
			{#each STATUS_ORDER as st (st)}
				{@const row = statusCounts.find((s) => s.status === st)}
				<div
					class="funnel-seg"
					class:ink-light={STATUS_RAMP[st].ink === 'light'}
					style="background:{STATUS_RAMP[st].bg}"
					title="{st}: {row?.cnt ?? 0} orders, {row?.qty ?? 0} units"
				>
					<div class="funnel-value">{row?.cnt ?? 0}</div>
					<div class="funnel-label">{st}</div>
				</div>
			{/each}
		</div>
	</section>

	<section>
		<div class="section-head">
			<h2>Revenue by region &times; category</h2>
			<span class="section-note">last 5 min &middot; stream joined with static dimension tables</span>
		</div>
		<div class="table-frame">
			<table>
				<thead>
					<tr><th>Region</th><th>Category</th><th class="num">Revenue</th><th class="bar-col"></th></tr>
				</thead>
				<tbody>
					{#each revenueByRegionCategory as r (r.region + r.category)}
						<tr>
							<td class="cap">{r.region}</td>
							<td class="muted">{r.category}</td>
							<td class="num tab">${formatMoney(r.revenue)}</td>
							<td class="bar-col">
								<div class="meter-track" title="${formatMoney(r.revenue)}">
									<div class="meter-fill" style="width:{(r.revenue / maxRevenue) * 100}%"></div>
								</div>
							</td>
						</tr>
					{/each}
					{#if revenueByRegionCategory.length === 0}
						<tr><td colspan="4" class="empty">waiting for data&hellip;</td></tr>
					{/if}
				</tbody>
			</table>
		</div>
	</section>

	<section>
		<div class="section-head">
			<h2>Recent order activity</h2>
			<span class="section-note">one row per order_id &middot; current state, not event history</span>
		</div>
		<div class="table-frame">
			<table>
				<thead>
					<tr><th>Order</th><th>Customer</th><th>Product</th><th>Status</th><th class="num">Qty</th><th>Time</th></tr>
				</thead>
				<tbody>
					{#each recentOrders as o (o.order_id)}
						<tr>
							<td class="mono muted">{o.order_id.slice(0, 8)}</td>
							<td class="tab">{o.customer_id}</td>
							<td class="tab">{o.product_id}</td>
							<td>
								<span class="pill" class:ink-light={STATUS_RAMP[o.status]?.ink === 'light'} style="background:{STATUS_RAMP[o.status]?.bg ?? '#898781'}">
									{o.status}
								</span>
							</td>
							<td class="num tab">{o.quantity}</td>
							<td class="muted tab">{formatIST(o.event_ts)}</td>
						</tr>
					{/each}
					{#if recentOrders.length === 0}
						<tr><td colspan="6" class="empty">waiting for data&hellip;</td></tr>
					{/if}
				</tbody>
			</table>
		</div>
	</section>
</main>
</div>

<style>
	:global(html) {
		color-scheme: light;
	}
	:global(body) {
		margin: 0;
		background: #f9f9f7; /* page plane */
	}

	.page {
		--surface: #fcfcfb;
		--ink: #0b0b0b;
		--ink-dim: #52514e;
		--ink-muted: #898781;
		--hairline: #e1e0d9;
		--border: rgba(11, 11, 11, 0.1);
		--blue: #2a78d6;
		--blue-track: #cde2fb;
		--good: #0ca30c;
		--critical: #d03b3b;
		font-family:
			system-ui,
			-apple-system,
			'Segoe UI',
			sans-serif;
		color: var(--ink);
	}

	main {
		max-width: 1040px;
		margin: 0 auto;
		padding: 2.5rem 1.5rem 4rem;
	}

	.tab {
		font-variant-numeric: tabular-nums;
	}
	.mono {
		font-family: ui-monospace, 'SF Mono', Consolas, monospace;
		font-size: 0.85em;
	}
	.cap {
		text-transform: capitalize;
	}
	.muted {
		color: var(--ink-muted);
	}

	.page-head {
		display: flex;
		align-items: flex-start;
		justify-content: space-between;
		gap: 1.5rem;
		flex-wrap: wrap;
		margin-bottom: 2.5rem;
	}
	h1 {
		font-size: 1.75rem;
		font-weight: 650;
		margin: 0;
		letter-spacing: -0.01em;
	}
	.subtitle {
		margin: 0.3rem 0 0;
		color: var(--ink-dim);
		font-size: 0.95rem;
	}
	.status-badge {
		display: inline-flex;
		align-items: center;
		gap: 0.5rem;
		background: var(--surface);
		border: 1px solid var(--border);
		border-radius: 999px;
		padding: 0.4rem 0.9rem;
		font-size: 0.82rem;
		color: var(--ink-dim);
		white-space: nowrap;
	}
	.status-badge .dot {
		width: 7px;
		height: 7px;
		border-radius: 50%;
		background: var(--good);
		box-shadow: 0 0 0 3px rgba(12, 163, 12, 0.15);
	}
	.status-badge.is-error .dot {
		background: var(--critical);
		box-shadow: 0 0 0 3px rgba(208, 59, 59, 0.15);
	}
	.err {
		color: var(--critical);
		font-size: 0.9rem;
		margin: -1.5rem 0 1.5rem;
	}

	section {
		margin-bottom: 2.75rem;
	}
	.section-head {
		display: flex;
		align-items: baseline;
		gap: 0.75rem;
		flex-wrap: wrap;
		margin-bottom: 1rem;
	}
	h2 {
		font-size: 1.05rem;
		font-weight: 600;
		margin: 0;
	}
	.section-note {
		font-size: 0.78rem;
		color: var(--ink-muted);
	}

	/* ---- status funnel ---- */
	.funnel {
		display: flex;
		gap: 2px; /* surface-gap spacer, not a border */
		border-radius: 10px;
		overflow: hidden;
	}
	.funnel-seg {
		flex: 1;
		padding: 1.1rem 0.5rem 0.9rem;
		text-align: center;
		color: var(--ink);
		transition: filter 0.15s ease;
	}
	.funnel-seg:hover {
		filter: brightness(1.06);
	}
	.funnel-seg.ink-light {
		color: #ffffff;
	}
	.funnel-value {
		font-size: 1.9rem;
		font-weight: 650;
		line-height: 1.1;
	}
	.funnel-label {
		margin-top: 0.3rem;
		font-size: 0.72rem;
		text-transform: uppercase;
		letter-spacing: 0.06em;
		opacity: 0.85;
	}

	/* ---- tables ---- */
	.table-frame {
		background: var(--surface);
		border: 1px solid var(--border);
		border-radius: 10px;
		overflow-x: auto;
	}
	table {
		width: 100%;
		border-collapse: collapse;
	}
	th,
	td {
		text-align: left;
		padding: 0.6rem 0.9rem;
		font-size: 0.88rem;
		border-bottom: 1px solid var(--hairline);
		white-space: nowrap;
	}
	th {
		color: var(--ink-muted);
		font-weight: 600;
		font-size: 0.72rem;
		text-transform: uppercase;
		letter-spacing: 0.05em;
	}
	tbody tr:last-child td {
		border-bottom: none;
	}
	tbody tr:hover td {
		background: rgba(42, 120, 214, 0.04);
	}
	.num {
		text-align: right;
	}
	.empty {
		color: var(--ink-muted);
		text-align: center;
		padding: 1.4rem;
	}

	/* ---- magnitude bar (sequential hue, meter contract) ---- */
	.bar-col {
		width: 140px;
	}
	.meter-track {
		width: 100%;
		height: 8px;
		border-radius: 999px;
		background: var(--blue-track);
		overflow: hidden;
	}
	.meter-fill {
		height: 100%;
		border-radius: 999px;
		background: var(--blue);
		transition: width 0.4s ease;
	}

	/* ---- status pill (same ramp as the funnel, for a coherent system) ---- */
	.pill {
		display: inline-block;
		padding: 0.2rem 0.65rem;
		border-radius: 999px;
		font-size: 0.75rem;
		text-transform: capitalize;
		color: var(--ink);
	}
	.pill.ink-light {
		color: #ffffff;
	}
</style>
