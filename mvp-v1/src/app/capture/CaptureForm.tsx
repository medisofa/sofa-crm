"use client";
import { FormEvent, useEffect, useState } from "react";

type Org={organization_id:string;organization_name:string};
type Provider={id:string;full_name:string};
type Ars={id:string;name:string};
type Tariff={id:string;amount:number;procedure:{id:string;name:string;internal_code:string;simon_code?:string|null;cups_code?:string|null}};

export default function CaptureForm({ organizations }:{ organizations:Org[] }) {
  const [org,setOrg]=useState(organizations[0]?.organization_id ?? "");
  const [providers,setProviders]=useState<Provider[]>([]);
  const [ars,setArs]=useState<Ars[]>([]);
  const [provider,setProvider]=useState("");
  const [payer,setPayer]=useState("");
  const [serviceDate,setServiceDate]=useState(new Date().toISOString().slice(0,10));
  const [tariffs,setTariffs]=useState<Tariff[]>([]);
  const [proc,setProc]=useState("");
  const [status,setStatus]=useState("");

  useEffect(()=>{ if(!org)return; fetch(`/api/v1/catalogs?organization_id=${org}`).then(r=>r.json()).then(j=>{setProviders(j.data?.providers??[]);setArs(j.data?.ars??[]);}); },[org]);
  useEffect(()=>{ if(!org||!provider||!payer||!serviceDate){setTariffs([]);return;} fetch(`/api/v1/catalogs?organization_id=${org}&provider_id=${provider}&ars_id=${payer}&service_date=${serviceDate}`).then(r=>r.json()).then(j=>setTariffs(j.data?.tariffs??[])); },[org,provider,payer,serviceDate]);

  async function submit(e:FormEvent<HTMLFormElement>){
    e.preventDefault(); setStatus("Guardando…");
    const fd=new FormData(e.currentTarget);
    const t=tariffs.find(x=>x.procedure.id===proc);
    if(!t){setStatus("Seleccione un servicio vigente.");return;}
    const body={
      organization_id:org,provider_id:provider,ars_id:payer,service_date:serviceDate,
      patient_name:String(fd.get("patient_name")||""),member_number:String(fd.get("member_number")||""),
      authorization_number:String(fd.get("authorization_number")||"")||null,procedure_id:proc,
      quantity:Number(fd.get("quantity")||1),unit_amount:Number(t.amount),notes:String(fd.get("notes")||"")||null
    };
    const r=await fetch("/api/v1/claims",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify(body)});
    const j=await r.json();
    if(!r.ok){setStatus("No se pudo guardar. Revise los datos.");return;}
    setStatus(`Guardada ${j.data.folio}`);
    e.currentTarget.reset();
    setProc("");
  }

  const field = "mt-1 block w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 shadow-sm focus:border-slate-500 focus:outline-none focus:ring-1 focus:ring-slate-500";
  const label = "block text-sm font-medium text-slate-700";
  const sectionTitle = "text-xs font-medium uppercase tracking-wide text-slate-400";
  const isError = status.startsWith("No se pudo") || status.startsWith("Seleccione");
  const isSuccess = status.startsWith("Guardada");

  return <form onSubmit={submit} className="mx-auto max-w-2xl overflow-hidden rounded-lg border border-slate-200 bg-white shadow-sm">
    <div className="border-b border-slate-200 px-6 py-4">
      <h2 className="text-base font-semibold text-slate-900">Nueva reclamación</h2>
      <p className="mt-1 text-sm text-slate-500">Complete los datos del servicio prestado</p>
    </div>

    <div className="space-y-6 px-6 py-5">
      <div>
        <p className={sectionTitle}>Procedencia</p>
        <div className="mt-3 grid grid-cols-1 gap-4 sm:grid-cols-3">
          <label className={label}>Consultorio
            <select className={field} value={org} onChange={e=>setOrg(e.target.value)} required>{organizations.map(o=><option key={o.organization_id} value={o.organization_id}>{o.organization_name}</option>)}</select>
          </label>
          <label className={label}>Médico
            <select className={field} value={provider} onChange={e=>setProvider(e.target.value)} required><option value="">Seleccione</option>{providers.map(p=><option key={p.id} value={p.id}>{p.full_name}</option>)}</select>
          </label>
          <label className={label}>ARS
            <select className={field} value={payer} onChange={e=>setPayer(e.target.value)} required><option value="">Seleccione</option>{ars.map(a=><option key={a.id} value={a.id}>{a.name}</option>)}</select>
          </label>
        </div>
      </div>

      <div>
        <p className={sectionTitle}>Paciente</p>
        <div className="mt-3 grid grid-cols-1 gap-4 sm:grid-cols-2">
          <label className={`${label} sm:col-span-2`}>Nombre completo
            <input className={field} name="patient_name" maxLength={150} required />
          </label>
          <label className={label}>NSS / afiliado
            <input className={field} name="member_number" maxLength={60} required />
          </label>
          <label className={label}>Autorización
            <input className={field} name="authorization_number" maxLength={80} placeholder="Opcional" />
          </label>
        </div>
      </div>

      <div>
        <p className={sectionTitle}>Servicio</p>
        <div className="mt-3 grid grid-cols-1 gap-4 sm:grid-cols-[2fr_1fr_1fr]">
          <label className={label}>Procedimiento
            <select className={field} value={proc} onChange={e=>setProc(e.target.value)} required><option value="">Seleccione</option>{tariffs.map(t=><option key={t.id} value={t.procedure.id}>{t.procedure.name} · RD$ {Number(t.amount).toFixed(2)}</option>)}</select>
          </label>
          <label className={label}>Fecha
            <input className={field} value={serviceDate} onChange={e=>setServiceDate(e.target.value)} type="date" required />
          </label>
          <label className={label}>Cantidad
            <input className={field} name="quantity" type="number" min={1} max={99} defaultValue={1} required />
          </label>
        </div>
      </div>

      <label className={label}>Notas
        <textarea className={field} name="notes" maxLength={500} rows={3} />
      </label>
    </div>

    <div className="flex items-center justify-between gap-4 border-t border-slate-200 bg-slate-50 px-6 py-4">
      <p aria-live="polite" className={`text-sm ${isError ? "text-red-600" : isSuccess ? "text-emerald-600" : "text-slate-500"}`}>{status}</p>
      <button type="submit" className="rounded-md bg-slate-900 px-4 py-2 text-sm font-medium text-white hover:bg-slate-800">Guardar reclamación</button>
    </div>
  </form>;
}
