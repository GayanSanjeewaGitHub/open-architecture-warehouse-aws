<script lang="ts">
	// Simulates N concurrent dashboard clients (instead of literally opening N
	// browser tabs) and caps how many requests run at once with a semaphore --
	// the client-side half of "limit query parallelism". The server-side half
	// is the orders table's quota.maxQueriesPerSecond: 15 config -- together
	// they demonstrate the mitigation Uber's engineering blog describes for
	// "a noisy dashboard saturating broker CPU."

	let clientCount = $state(20);
	let concurrencyLimit = $state(15);
	let running = $state(false);

	type ClientState = {
		id: number;
		status: 'idle' | 'queued' | 'in-flight' | 'ok' | 'error';
		lastMs: number | null;
		completed: number;
		errors: number;
	};

	let clients = $state<ClientState[]>([]);
	let inFlight = $state(0);
	let queued = $state(0);

	class Semaphore {
		private available: number;
		private waiters: (() => void)[] = [];
		constructor(n: number) {
			this.available = n;
		}
		async acquire() {
			if (this.available > 0) {
				this.available--;
				return;
			}
			await new Promise<void>((resolve) => this.waiters.push(resolve));
		}
		release() {
			this.available++;
			this.pump();
		}
		private pump() {
			while (this.available > 0 && this.waiters.length > 0) {
				this.available--;
				this.waiters.shift()!();
			}
		}
	}

	let sem = new Semaphore(concurrencyLimit);

	function jitter(min: number, max: number) {
		return min + Math.random() * (max - min);
	}

	async function clientLoop(c: ClientState) {
		while (running) {
			c.status = 'queued';
			queued++;
			await sem.acquire();
			queued--;
			if (!running) {
				sem.release();
				break;
			}
			c.status = 'in-flight';
			inFlight++;
			const t0 = performance.now();
			try {
				const res = await fetch('/api/stats');
				const data = await res.json();
				c.lastMs = Math.round(performance.now() - t0);
				if (!res.ok || data.error) {
					c.status = 'error';
					c.errors++;
				} else {
					c.status = 'ok';
					c.completed++;
				}
			} catch {
				c.status = 'error';
				c.errors++;
				c.lastMs = Math.round(performance.now() - t0);
			} finally {
				inFlight--;
				sem.release();
			}
			await new Promise((r) => setTimeout(r, jitter(300, 900)));
		}
		c.status = 'idle';
	}

	function start() {
		if (running) return;
		running = true;
		sem = new Semaphore(concurrencyLimit);
		clients = Array.from({ length: clientCount }, (_, i) => ({
			id: i + 1,
			status: 'idle',
			lastMs: null,
			completed: 0,
			errors: 0
		}));
		clients.forEach((c) => clientLoop(c));
	}

	function stop() {
		running = false;
	}
</script>

<main>
	<header>
		<div>
			<h1>Load test &mdash; simulated concurrent clients</h1>
			<p class="subtitle">
				{clientCount} simulated dashboard tabs, each polling <code>/api/stats</code> on its own
				loop &mdash; capped at <b>{concurrencyLimit}</b> in flight at once, the rest wait their turn.
			</p>
		</div>
		<a href="/" class="back">&larr; back to dashboard</a>
	</header>

	<div class="controls">
		<label>
			Clients
			<input type="number" min="1" max="100" bind:value={clientCount} disabled={running} />
		</label>
		<label>
			Concurrency limit
			<input type="number" min="1" max="100" bind:value={concurrencyLimit} disabled={running} />
		</label>
		{#if !running}
			<button class="primary" onclick={start}>Start</button>
		{:else}
			<button class="danger" onclick={stop}>Stop</button>
		{/if}
	</div>

	<div class="summary">
		<div class="stat">
			<div class="stat-value">{inFlight}</div>
			<div class="stat-label">in flight</div>
		</div>
		<div class="stat">
			<div class="stat-value">{queued}</div>
			<div class="stat-label">queued (waiting for a slot)</div>
		</div>
		<div class="stat">
			<div class="stat-value">{clients.reduce((s, c) => s + c.completed, 0)}</div>
			<div class="stat-label">completed</div>
		</div>
		<div class="stat">
			<div class="stat-value" class:bad={clients.some((c) => c.errors > 0)}>
				{clients.reduce((s, c) => s + c.errors, 0)}
			</div>
			<div class="stat-label">errors (incl. table quota 429s)</div>
		</div>
	</div>

	<div class="grid">
		{#each clients as c (c.id)}
			<div class="card status-{c.status}">
				<div class="card-head">
					<span>client {c.id}</span>
					<span class="pill pill-{c.status}">{c.status}</span>
				</div>
				<div class="card-body">
					<span class="ms">{c.lastMs !== null ? `${c.lastMs}ms` : '--'}</span>
					<span class="counts">{c.completed} ok &middot; {c.errors} err</span>
				</div>
			</div>
		{/each}
		{#if clients.length === 0}
			<p class="empty">Press Start to launch {clientCount} simulated clients.</p>
		{/if}
	</div>
</main>

<style>
	:global(body) {
		margin: 0;
		background: #f9f9f7;
	}
	main {
		max-width: 1040px;
		margin: 0 auto;
		padding: 2.5rem 1.5rem 4rem;
		font-family: system-ui, -apple-system, 'Segoe UI', sans-serif;
		color: #0b0b0b;
	}
	header {
		display: flex;
		justify-content: space-between;
		align-items: flex-start;
		gap: 1rem;
		flex-wrap: wrap;
		margin-bottom: 1.5rem;
	}
	h1 {
		font-size: 1.5rem;
		margin: 0 0 0.3rem;
	}
	.subtitle {
		margin: 0;
		color: #52514e;
		font-size: 0.92rem;
		max-width: 60ch;
	}
	.subtitle code {
		background: #fcfcfb;
		border: 1px solid rgba(11, 11, 11, 0.1);
		border-radius: 4px;
		padding: 0 4px;
	}
	.back {
		font-size: 0.85rem;
		color: #2a78d6;
		text-decoration: none;
		white-space: nowrap;
	}

	.controls {
		display: flex;
		gap: 1.25rem;
		align-items: flex-end;
		flex-wrap: wrap;
		background: #fcfcfb;
		border: 1px solid rgba(11, 11, 11, 0.1);
		border-radius: 10px;
		padding: 1rem 1.25rem;
		margin-bottom: 1.5rem;
	}
	label {
		display: flex;
		flex-direction: column;
		gap: 0.3rem;
		font-size: 0.78rem;
		color: #898781;
		text-transform: uppercase;
		letter-spacing: 0.04em;
	}
	input {
		width: 90px;
		padding: 0.4rem 0.5rem;
		border: 1px solid #e1e0d9;
		border-radius: 6px;
		font-size: 0.95rem;
		font-variant-numeric: tabular-nums;
	}
	button {
		padding: 0.5rem 1.2rem;
		border-radius: 8px;
		border: none;
		font-weight: 600;
		cursor: pointer;
		font-size: 0.9rem;
	}
	button.primary {
		background: #2a78d6;
		color: white;
	}
	button.danger {
		background: #d03b3b;
		color: white;
	}

	.summary {
		display: grid;
		grid-template-columns: repeat(4, 1fr);
		gap: 2px;
		border-radius: 10px;
		overflow: hidden;
		margin-bottom: 1.5rem;
	}
	.stat {
		background: #fcfcfb;
		padding: 1rem;
		text-align: center;
	}
	.stat-value {
		font-size: 1.7rem;
		font-weight: 650;
		font-variant-numeric: tabular-nums;
	}
	.stat-value.bad {
		color: #d03b3b;
	}
	.stat-label {
		font-size: 0.72rem;
		color: #898781;
		text-transform: uppercase;
		letter-spacing: 0.04em;
		margin-top: 0.25rem;
	}

	.grid {
		display: grid;
		grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
		gap: 10px;
	}
	.card {
		background: #fcfcfb;
		border: 1px solid rgba(11, 11, 11, 0.1);
		border-radius: 8px;
		padding: 0.7rem 0.8rem;
		transition: border-color 0.2s;
	}
	.card.status-in-flight {
		border-color: #2a78d6;
	}
	.card.status-error {
		border-color: #d03b3b;
	}
	.card-head {
		display: flex;
		justify-content: space-between;
		align-items: center;
		font-size: 0.78rem;
		color: #52514e;
		margin-bottom: 0.5rem;
	}
	.pill {
		font-size: 0.65rem;
		padding: 0.15rem 0.5rem;
		border-radius: 999px;
		text-transform: uppercase;
		letter-spacing: 0.03em;
		background: #e1e0d9;
		color: #52514e;
	}
	.pill-in-flight {
		background: #2a78d6;
		color: white;
	}
	.pill-queued {
		background: #eda100;
		color: white;
	}
	.pill-ok {
		background: #cde2fb;
		color: #184f95;
	}
	.pill-error {
		background: #d03b3b;
		color: white;
	}
	.card-body {
		display: flex;
		justify-content: space-between;
		align-items: baseline;
		font-variant-numeric: tabular-nums;
	}
	.ms {
		font-weight: 650;
	}
	.counts {
		font-size: 0.75rem;
		color: #898781;
	}
	.empty {
		color: #898781;
		grid-column: 1 / -1;
	}
</style>
