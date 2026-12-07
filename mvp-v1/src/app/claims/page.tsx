import { requireUser } from "@/lib/auth/context";

const PAGE_SIZE = 10;
const STATUSES = ["pending", "submitted", "paid", "denied"] as const;

const STATUS_STYLES: Record<string, string> = {
  pending: "bg-amber-100 text-amber-800",
  submitted: "bg-blue-100 text-blue-800",
  paid: "bg-emerald-100 text-emerald-800",
  denied: "bg-red-100 text-red-800"
};

const STATUS_LABELS: Record<string, string> = {
  pending: "pendiente",
  submitted: "enviada",
  paid: "pagada",
  denied: "rechazada"
};

interface ClaimsPageProps {
  searchParams: Promise<{ q?: string; status?: string; page?: string }>;
}

export default async function ClaimsPage({ searchParams }: ClaimsPageProps) {
  const params = await searchParams;
  const { supabase } = await requireUser();

  const q = params.q?.trim() ?? "";
  const status = params.status ?? "";
  const page = Math.max(Number(params.page ?? "0") || 0, 0);

  let query = supabase
    .from("claims_v1")
    .select("id,folio,service_date,patient_name,amount,status,organization_id", { count: "exact" })
    .order("created_at", { ascending: false })
    .range(page * PAGE_SIZE, page * PAGE_SIZE + PAGE_SIZE - 1);

  if (q) query = query.or(`folio.ilike.%${q}%,patient_name.ilike.%${q}%`);
  if (status) query = query.eq("status", status);

  const { data, error, count } = await query;
  if (error) throw error;

  const rows = data ?? [];
  const total = count ?? 0;

  const counts = await Promise.all(
    STATUSES.map(async s => {
      const { count: c } = await supabase
        .from("claims_v1")
        .select("id", { count: "exact", head: true })
        .eq("status", s);
      return [s, c ?? 0] as const;
    })
  );
  const countByStatus = Object.fromEntries(counts);

  const monthStart = new Date();
  monthStart.setDate(1);
  const { data: monthRows } = await supabase
    .from("claims_v1")
    .select("amount")
    .gte("service_date", monthStart.toISOString().slice(0, 10));
  const monthTotal = (monthRows ?? []).reduce((sum, r) => sum + Number(r.amount), 0);

  const hasPrev = page > 0;
  const hasNext = (page + 1) * PAGE_SIZE < total;
  const linkFor = (nextPage: number) => {
    const sp = new URLSearchParams();
    if (q) sp.set("q", q);
    if (status) sp.set("status", status);
    sp.set("page", String(nextPage));
    return `/claims?${sp.toString()}`;
  };

  return (
    <main className="mx-auto max-w-5xl px-6 py-8">
      <h1 className="text-2xl font-semibold text-slate-900">Reclamaciones</h1>
      <p className="mt-1 text-sm text-slate-500">La consulta está filtrada por RLS en PostgreSQL.</p>

      <div className="mt-6 grid grid-cols-2 gap-3 sm:grid-cols-4">
        <div className="rounded-lg bg-slate-100 p-4">
          <p className="text-sm text-slate-500">Total del mes</p>
          <p className="mt-1 text-xl font-semibold text-slate-900">
            RD$ {monthTotal.toLocaleString("es-DO", { minimumFractionDigits: 2 })}
          </p>
        </div>
        <div className="rounded-lg bg-slate-100 p-4">
          <p className="text-sm text-slate-500">Pendientes</p>
          <p className="mt-1 text-xl font-semibold text-amber-700">{countByStatus.pending}</p>
        </div>
        <div className="rounded-lg bg-slate-100 p-4">
          <p className="text-sm text-slate-500">Pagadas</p>
          <p className="mt-1 text-xl font-semibold text-emerald-700">{countByStatus.paid}</p>
        </div>
        <div className="rounded-lg bg-slate-100 p-4">
          <p className="text-sm text-slate-500">Rechazadas</p>
          <p className="mt-1 text-xl font-semibold text-red-700">{countByStatus.denied}</p>
        </div>
      </div>

      <div className="mt-6 overflow-x-auto rounded-lg border border-slate-200 bg-white shadow-sm">
        <form method="get" className="flex flex-wrap items-center gap-3 border-b border-slate-200 px-4 py-3">
          <input
            type="text"
            name="q"
            defaultValue={q}
            placeholder="Buscar paciente o folio"
            className="w-56 rounded-md border border-slate-300 px-3 py-1.5 text-sm focus:border-slate-500 focus:outline-none focus:ring-1 focus:ring-slate-500"
          />
          <select name="status" defaultValue={status} className="rounded-md border border-slate-300 px-2 py-1.5 text-sm">
            <option value="">Todos los estados</option>
            {STATUSES.map(s => <option key={s} value={s}>{STATUS_LABELS[s]}</option>)}
          </select>
          <button type="submit" className="rounded-md border border-slate-300 px-3 py-1.5 text-sm font-medium hover:bg-slate-50">
            Filtrar
          </button>
        </form>

        <table className="w-full text-left text-sm">
          <thead className="bg-slate-50 text-xs uppercase tracking-wide text-slate-500">
            <tr>
              <th className="px-4 py-3 font-medium">Folio</th>
              <th className="px-4 py-3 font-medium">Fecha</th>
              <th className="px-4 py-3 font-medium">Paciente</th>
              <th className="px-4 py-3 font-medium text-right">Monto</th>
              <th className="px-4 py-3 font-medium">Estado</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-100">
            {rows.length === 0 && (
              <tr><td colSpan={5} className="px-4 py-6 text-center text-slate-400">Sin reclamaciones registradas.</td></tr>
            )}
            {rows.map(r => (
              <tr key={r.id} className="hover:bg-slate-50">
                <td className="px-4 py-3 font-medium text-slate-700">{r.folio}</td>
                <td className="px-4 py-3 text-slate-600">{r.service_date}</td>
                <td className="px-4 py-3 text-slate-600">
                  <div className="flex items-center gap-2">
                    <span className="flex h-6 w-6 items-center justify-center rounded-full bg-blue-100 text-[11px] font-medium text-blue-800">
                      {r.patient_name.split(" ").map((p: string) => p[0]).slice(0, 2).join("").toUpperCase()}
                    </span>
                    {r.patient_name}
                  </div>
                </td>
                <td className="px-4 py-3 text-right text-slate-700">
                  RD$ {Number(r.amount).toLocaleString("es-DO", { minimumFractionDigits: 2 })}
                </td>
                <td className="px-4 py-3">
                  <span className={`rounded-full px-2.5 py-1 text-xs font-medium ${STATUS_STYLES[r.status] ?? "bg-slate-100 text-slate-700"}`}>
                    {STATUS_LABELS[r.status] ?? r.status}
                  </span>
                </td>
              </tr>
            ))}
          </tbody>
        </table>

        <div className="flex items-center justify-between border-t border-slate-200 px-4 py-3">
          <p className="text-xs text-slate-500">
            Mostrando {rows.length === 0 ? 0 : page * PAGE_SIZE + 1}-{page * PAGE_SIZE + rows.length} de {total}
          </p>
          <div className="flex gap-2">
            {hasPrev
              ? <a href={linkFor(page - 1)} className="rounded-md border border-slate-300 px-3 py-1 text-xs font-medium hover:bg-slate-50">Anterior</a>
              : <span className="rounded-md border border-slate-200 px-3 py-1 text-xs text-slate-300">Anterior</span>}
            {hasNext
              ? <a href={linkFor(page + 1)} className="rounded-md border border-slate-300 px-3 py-1 text-xs font-medium hover:bg-slate-50">Siguiente</a>
              : <span className="rounded-md border border-slate-200 px-3 py-1 text-xs text-slate-300">Siguiente</span>}
          </div>
        </div>
      </div>
    </main>
  );
}
