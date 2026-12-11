import type { ReactNode } from "react";
import "./globals.css";

export const metadata = {
  title: "SOFA · Soluciones de Facturación Médica",
  description: "Gestión segura de reclamaciones médicas"
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="es">
      <body className="min-h-screen bg-slate-50 font-sans text-slate-900 antialiased">
        {children}
      </body>
    </html>
  );
}
