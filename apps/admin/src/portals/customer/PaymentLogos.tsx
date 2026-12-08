import React from 'react';

export interface NetbankingBankItem {
  code: string;
  name: string;
  aliases?: string;
}

export const SUPPORTED_NETBANKING_BANKS: NetbankingBankItem[] = [
  { code: 'SBIN', name: 'State Bank of India (SBI)', aliases: 'sbi state bank' },
  { code: 'HDFC', name: 'HDFC Bank', aliases: 'hdfc housing' },
  { code: 'ICIC', name: 'ICICI Bank', aliases: 'icici' },
  { code: 'UTIB', name: 'Axis Bank', aliases: 'axis uti' },
  { code: 'KKBK', name: 'Kotak Mahindra Bank', aliases: 'kotak mahindra' },
  { code: 'BARB_R', name: 'Bank of Baroda', aliases: 'bob baroda barb' },
  { code: 'PUNB_R', name: 'Punjab National Bank (PNB)', aliases: 'pnb punjab national punb' },
  { code: 'CNRB', name: 'Canara Bank', aliases: 'canara' },
  { code: 'UBIN', name: 'Union Bank of India', aliases: 'union bank' },
  { code: 'IDIB', name: 'Indian Bank', aliases: 'indian bank' },
  { code: 'YESB', name: 'Yes Bank', aliases: 'yes bank' },
  { code: 'INDB', name: 'IndusInd Bank', aliases: 'indusind' },
  { code: 'IDFB', name: 'IDFC FIRST Bank', aliases: 'idfc first' },
  { code: 'FDRL', name: 'Federal Bank', aliases: 'federal' },
  { code: 'IOBA', name: 'Indian Overseas Bank', aliases: 'iob indian overseas' },
  { code: 'BKID', name: 'Bank of India', aliases: 'boi bank of india' },
  { code: 'CBIN', name: 'Central Bank of India', aliases: 'cbi central bank' },
  { code: 'MAHB', name: 'Bank of Maharashtra', aliases: 'bom mahabank maharashtra' },
  { code: 'UCBA', name: 'UCO Bank', aliases: 'uco' },
  { code: 'PSIB', name: 'Punjab & Sind Bank', aliases: 'psb punjab sind' },
  { code: 'BDBL', name: 'Bandhan Bank', aliases: 'bandhan' },
  { code: 'KARB', name: 'Karnataka Bank', aliases: 'karnataka' },
  { code: 'SIBL', name: 'South Indian Bank', aliases: 'sib south indian' },
  { code: 'RATN', name: 'RBL Bank', aliases: 'rbl ratnakar' },
  { code: 'KVBL', name: 'Karur Vysya Bank', aliases: 'kvb karur vysya' },
  { code: 'CIUB', name: 'City Union Bank', aliases: 'cub city union' },
  { code: 'TMBL', name: 'Tamilnad Mercantile Bank', aliases: 'tmb tamilnad' },
  { code: 'JAKA', name: 'Jammu & Kashmir Bank', aliases: 'jkbank jammu kashmir' },
  { code: 'IBKL', name: 'IDBI Bank', aliases: 'idbi industrial development' },
];

export function mergeSupportedBanks(apiBanks?: Array<{ code: string; name: string }>): NetbankingBankItem[] {
  const seen = new Set<string>();
  const out: NetbankingBankItem[] = [];
  const apiMap = new Map<string, string>();
  for (const b of apiBanks || []) {
    const code = (b.code || '').toUpperCase();
    if (code) apiMap.set(code, b.name || code);
  }
  for (const base of SUPPORTED_NETBANKING_BANKS) {
    seen.add(base.code);
    out.push({
      code: base.code,
      name: apiMap.get(base.code) || base.name,
      aliases: base.aliases || '',
    });
  }
  for (const b of apiBanks || []) {
    const code = (b.code || '').toUpperCase();
    if (!code || seen.has(code)) continue;
    seen.add(code);
    out.push({ code, name: b.name || code, aliases: '' });
  }
  return out;
}

export function getBankDisplayName(code: string, apiBanks?: Array<{ code: string; name: string }>): string {
  const up = (code || '').trim().toUpperCase();
  const fromApi = (apiBanks || []).find((b) => (b.code || '').toUpperCase() === up);
  if (fromApi?.name) return fromApi.name;
  const fromBase = SUPPORTED_NETBANKING_BANKS.find((b) => b.code === up);
  return fromBase?.name || up;
}

export const UpiAppLogo: React.FC<{ optionKey: string; size?: number }> = ({ optionKey, size = 36 }) => {
  const key = (optionKey || '').toUpperCase();
  if (key === 'UPI_GPAY') {
    return (
      <span
        className="inline-flex items-center justify-center rounded-xl bg-white border border-[#DADCE0] shrink-0"
        style={{ width: size, height: size }}
        aria-label="Google Pay"
      >
        <svg viewBox="0 0 24 24" style={{ width: size * 0.62, height: size * 0.62 }}>
          <path fill="#4285F4" d="M23.49 12.27c0-.79-.07-1.54-.19-2.27H12v4.51h6.47a5.54 5.54 0 0 1-2.4 3.63v3.02h3.88c2.27-2.09 3.54-5.17 3.54-8.89z" />
          <path fill="#34A853" d="M12 24c3.24 0 5.95-1.08 7.93-2.91l-3.88-3.02c-1.08.72-2.45 1.15-4.05 1.15-3.12 0-5.77-2.11-6.72-4.96H1.28v3.11A12 12 0 0 0 12 24z" />
          <path fill="#FBBC05" d="M5.28 14.26A7.2 7.2 0 0 1 4.9 12c0-.78.14-1.54.38-2.26V6.63H1.28A12 12 0 0 0 0 12c0 1.94.46 3.77 1.28 5.37l4-3.11z" />
          <path fill="#EA4335" d="M12 4.78c1.76 0 3.34.61 4.58 1.8l3.43-3.43C17.95 1.19 15.24 0 12 0A12 12 0 0 0 1.28 6.63l4 3.11C6.23 6.89 8.88 4.78 12 4.78z" />
        </svg>
      </span>
    );
  }
  if (key === 'UPI_PHONEPE') {
    return (
      <span
        className="inline-flex items-center justify-center rounded-xl bg-[#5F259F] text-white font-black shrink-0"
        style={{ width: size, height: size, fontSize: size * 0.5 }}
        aria-label="PhonePe"
      >
        पे
      </span>
    );
  }
  if (key === 'UPI_PAYTM') {
    const pillWidth = size < 28 ? Math.round(size * 1.65) : size;
    return (
      <span
        className="inline-flex flex-col items-center justify-between rounded-xl bg-white border border-[#D0E6F5] overflow-hidden shrink-0"
        style={{ width: pillWidth, height: size }}
        aria-label="Paytm"
      >
        <span
          className="flex-1 flex items-center justify-center leading-none px-1 whitespace-nowrap"
          style={{ fontSize: size < 28 ? Math.max(8, Math.round(size * 0.34)) : Math.max(9, Math.round(size * 0.24)) }}
        >
          <strong className="text-[#002970] font-black tracking-tighter">Pay</strong>
          <strong className="text-[#00BAF2] font-black tracking-tighter">tm</strong>
        </span>
        <span className="w-full bg-[#00BAF2]" style={{ height: Math.max(3, size * 0.13) }} />
      </span>
    );
  }
  if (key === 'UPI_BHIM') {
    return (
      <span
        className="inline-flex flex-col items-center justify-center rounded-xl bg-[#005B52] shrink-0"
        style={{ width: size, height: size }}
        aria-label="BHIM"
      >
        <svg viewBox="0 0 36 20" style={{ width: size * 0.68, height: size * 0.36 }}>
          <polygon points="13,1 22,10 9,19 15,10" fill="#FF6B00" />
          <polygon points="21,1 30,10 17,19 23,10" fill="#22C55E" />
        </svg>
        <span className="font-black text-white leading-none" style={{ fontSize: Math.max(7, size * 0.2) }}>
          BHIM
        </span>
      </span>
    );
  }
  return (
    <span
      className="inline-flex flex-col items-center justify-center rounded-xl bg-white border border-slate-200 shrink-0"
      style={{ width: size, height: size }}
      aria-label="UPI"
    >
      <svg viewBox="0 0 36 20" style={{ width: size * 0.7, height: size * 0.38 }}>
        <polygon points="13,1 22,10 9,19 15,10" fill="#FF6B00" />
        <polygon points="21,1 30,10 17,19 23,10" fill="#098A00" />
      </svg>
      <span className="font-black text-slate-700 leading-none" style={{ fontSize: Math.max(7, size * 0.2) }}>
        UPI
      </span>
    </span>
  );
};

export const CardNetworkLogo: React.FC<{ network: string; height?: number }> = ({ network, height = 22 }) => {
  const norm = (network || '').trim().toUpperCase();
  const width = Math.round(height * 1.58);
  if (norm.includes('VISA')) {
    return (
      <span
        className="inline-flex items-center justify-center rounded bg-white border border-slate-200 relative overflow-hidden shrink-0"
        style={{ width, height }}
        aria-label="Visa"
      >
        <span className="absolute top-0 left-0 bg-[#F7B600]" style={{ width: width * 0.22, height: height * 0.24 }} />
        <span className="font-black italic text-[#1434CB] leading-none" style={{ fontSize: height * 0.48 }}>
          VISA
        </span>
      </span>
    );
  }
  if (norm.includes('MASTER')) {
    return (
      <span
        className="inline-flex items-center justify-center rounded bg-[#1A1F36] shrink-0"
        style={{ width, height }}
        aria-label="Mastercard"
      >
        <svg viewBox="0 0 36 22" style={{ width: width * 0.85, height: height * 0.78 }}>
          <circle cx="13.5" cy="11" r="7.5" fill="#EB001B" />
          <circle cx="22.5" cy="11" r="7.5" fill="#F79E1B" />
          <path d="M18 5.2a7.5 7.5 0 0 1 0 11.6 7.5 7.5 0 0 1 0-11.6z" fill="#FF5F00" />
        </svg>
      </span>
    );
  }
  if (norm.includes('RUPAY')) {
    return (
      <span
        className="inline-flex items-center justify-center rounded bg-white border border-slate-200 px-1 gap-0.5 shrink-0"
        style={{ height }}
        aria-label="RuPay"
      >
        <span className="font-black leading-none text-[#1A1F71]" style={{ fontSize: height * 0.44 }}>
          Ru
        </span>
        <span className="font-black leading-none text-[#F37021]" style={{ fontSize: height * 0.44 }}>
          Pay
        </span>
        <svg viewBox="0 0 16 14" style={{ width: height * 0.36, height: height * 0.42 }}>
          <polygon points="3,1 10,7 1,13 5,7" fill="#F37021" />
          <polygon points="7,1 14,7 5,13 9,7" fill="#008B45" />
        </svg>
      </span>
    );
  }
  if (norm.includes('AMEX') || norm.includes('AMERICAN')) {
    return (
      <span
        className="inline-flex items-center justify-center rounded bg-[#006FCF] text-white font-black shrink-0"
        style={{ width, height, fontSize: height * 0.36 }}
        aria-label="American Express"
      >
        AMEX
      </span>
    );
  }
  if (norm.includes('DINER')) {
    return (
      <span
        className="inline-flex items-center justify-center rounded bg-white border border-slate-200 shrink-0"
        style={{ width, height }}
        aria-label="Diners Club"
      >
        <span
          className="rounded-full bg-[#004A97] text-white font-black flex items-center justify-center"
          style={{ width: height * 0.72, height: height * 0.72, fontSize: height * 0.28 }}
        >
          DC
        </span>
      </span>
    );
  }
  return (
    <span
      className="inline-flex items-center justify-center rounded bg-white border border-slate-200 shrink-0"
      style={{ width, height }}
      aria-label="Maestro"
    >
      <svg viewBox="0 0 36 22" style={{ width: width * 0.85, height: height * 0.78 }}>
        <circle cx="13.5" cy="11" r="7.5" fill="#EB001B" />
        <circle cx="22.5" cy="11" r="7.5" fill="#0099DF" />
        <path d="M18 5.2a7.5 7.5 0 0 1 0 11.6 7.5 7.5 0 0 1 0-11.6z" fill="#7375CF" />
      </svg>
    </span>
  );
};

export const CardNetworkStrip: React.FC<{ height?: number }> = ({ height = 20 }) => (
  <span className="inline-flex items-center gap-1">
    <CardNetworkLogo network="VISA" height={height} />
    <CardNetworkLogo network="MASTERCARD" height={height} />
    <CardNetworkLogo network="RUPAY" height={height} />
  </span>
);

function normalizeBankCode(code: string): string {
  const up = (code || '').trim().toUpperCase();
  if (up.startsWith('SBIN') || up === 'SBI') return 'SBIN';
  if (up.startsWith('HDFC')) return 'HDFC';
  if (up.startsWith('ICIC')) return 'ICIC';
  if (up.startsWith('UTIB') || up === 'AXIS') return 'UTIB';
  if (up.startsWith('KKBK') || up.includes('KOTAK')) return 'KKBK';
  if (up.startsWith('BARB') || up === 'BOB') return 'BARB';
  if (up.startsWith('PUNB') || up === 'PNB') return 'PUNB';
  if (up.startsWith('CNRB')) return 'CNRB';
  if (up.startsWith('UBIN')) return 'UBIN';
  if (up.startsWith('IDIB')) return 'IDIB';
  if (up.startsWith('YESB')) return 'YESB';
  if (up.startsWith('INDB')) return 'INDB';
  if (up.startsWith('IDFB')) return 'IDFB';
  if (up.startsWith('FDRL')) return 'FDRL';
  if (up.startsWith('IOBA')) return 'IOBA';
  if (up.startsWith('BKID')) return 'BKID';
  if (up.startsWith('CBIN')) return 'CBIN';
  if (up.startsWith('MAHB')) return 'MAHB';
  if (up.startsWith('UCBA')) return 'UCBA';
  if (up.startsWith('PSIB')) return 'PSIB';
  if (up.startsWith('BDBL')) return 'BDBL';
  if (up.startsWith('KARB')) return 'KARB';
  if (up.startsWith('SIBL')) return 'SIBL';
  if (up.startsWith('RATN')) return 'RATN';
  if (up.startsWith('KVBL')) return 'KVBL';
  if (up.startsWith('CIUB')) return 'CIUB';
  if (up.startsWith('TMBL')) return 'TMBL';
  if (up.startsWith('JAKA')) return 'JAKA';
  return up;
}

const FALLBACK_BANK_STYLES: Record<string, { bg: string; tag: string }> = {
  IOBA: { bg: '#0054A6', tag: 'IOB' },
  CBIN: { bg: '#004F9F', tag: 'CBI' },
  MAHB: { bg: '#0072BC', tag: 'BOM' },
  UCBA: { bg: '#0066B3', tag: 'UCO' },
  PSIB: { bg: '#1E7F43', tag: 'PSB' },
  BDBL: { bg: '#D71920', tag: 'BDN' },
  KARB: { bg: '#6B1D57', tag: 'KBL' },
  SIBL: { bg: '#D71920', tag: 'SIB' },
  RATN: { bg: '#1D3583', tag: 'RBL' },
  KVBL: { bg: '#006838', tag: 'KVB' },
  CIUB: { bg: '#1E3A8A', tag: 'CUB' },
  TMBL: { bg: '#581C87', tag: 'TMB' },
  JAKA: { bg: '#005A32', tag: 'J&K' },
  IBKL: { bg: '#00796B', tag: 'IDBI' },
};

export const BankLogo: React.FC<{ code: string; name?: string; size?: number }> = ({ code, name, size = 34 }) => {
  const c = normalizeBankCode(code);
  const renderMark = () => {
    switch (c) {
      case 'SBIN':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#F0F9FF" />
            <circle cx="18" cy="18" r="12.5" fill="#00B5EF" />
            <circle cx="18" cy="18" r="3.8" fill="#FFFFFF" />
            <rect x="16.7" y="18" width="2.6" height="13" fill="#FFFFFF" />
          </svg>
        );
      case 'HDFC':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#FFFFFF" />
            <rect x="6" y="6" width="24" height="24" fill="#ED232A" />
            <rect x="10.2" y="10.2" width="15.6" height="15.6" fill="#FFFFFF" />
            <rect x="16.2" y="5" width="3.6" height="26" fill="#FFFFFF" />
            <rect x="5" y="16.2" width="26" height="3.6" fill="#FFFFFF" />
            <rect x="13.5" y="13.5" width="9" height="9" fill="#004C8F" />
          </svg>
        );
      case 'ICIC':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#FFF7ED" />
            <circle cx="18" cy="18" r="13" fill="#B02A30" />
            <path d="M9 20 Q18 8 27 15 Q20 18 12 24 Z" fill="#F37E20" />
            <circle cx="19.5" cy="22.5" r="3" fill="#FFFFFF" />
          </svg>
        );
      case 'UTIB':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#FFFFFF" />
            <polygon points="18,5 30,29 23,29 18,18.5 13,29 6,29" fill="#97144D" />
            <polygon points="15.5,21 21.5,21 23.8,25.5 13.2,25.5" fill="#97144D" />
          </svg>
        );
      case 'KKBK':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#ED1C24" />
            <circle cx="13.2" cy="18" r="5.6" fill="none" stroke="#003874" strokeWidth="3.6" />
            <circle cx="22.8" cy="18" r="5.6" fill="none" stroke="#003874" strokeWidth="3.6" />
            <circle cx="13.2" cy="18" r="2.1" fill="#FFFFFF" />
            <circle cx="22.8" cy="18" r="2.1" fill="#FFFFFF" />
          </svg>
        );
      case 'BARB':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#F26522" />
            <path d="M7 24 A11 11 0 0 1 29 24" fill="none" stroke="#FFFFFF" strokeWidth="3.2" strokeLinecap="round" />
            <path d="M11.5 24 A6.5 6.5 0 0 1 24.5 24" fill="none" stroke="#FFFFFF" strokeWidth="3" strokeLinecap="round" />
            <rect x="6.5" y="23.5" width="23" height="2.8" fill="#FFFFFF" />
          </svg>
        );
      case 'PUNB':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#A20A3A" />
            <circle cx="18" cy="18" r="9.5" fill="none" stroke="#FFCC00" strokeWidth="3.2" strokeDasharray="46 14" />
            <line x1="18" y1="18" x2="18" y2="6.5" stroke="#FFCC00" strokeWidth="3.2" strokeLinecap="round" />
            <circle cx="18" cy="18" r="3.8" fill="#FFFFFF" />
          </svg>
        );
      case 'CNRB':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#ECFEFF" />
            <polygon points="18,6 29,18 18,24 7,18" fill="#00AEEF" />
            <polygon points="18,12 26,22 18,30 10,22" fill="#FDB813" />
          </svg>
        );
      case 'UBIN':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#FFFFFF" />
            <path d="M8 15 A8 9 0 0 0 24 15" fill="none" stroke="#005AAA" strokeWidth="4.2" strokeLinecap="round" />
            <path d="M12 21 A8 9 0 0 1 28 21" fill="none" stroke="#E31837" strokeWidth="4.2" strokeLinecap="round" />
          </svg>
        );
      case 'IDIB':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#1B3C87" />
            <circle cx="18" cy="18" r="10" fill="none" stroke="#F58220" strokeWidth="3" />
            <circle cx="18" cy="18" r="4.8" fill="#FFFFFF" />
          </svg>
        );
      case 'YESB':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#00529B" />
            <polyline points="8,18.5 15.5,25.5 28,10.5" fill="none" stroke="#FFFFFF" strokeWidth="4.2" strokeLinecap="round" strokeLinejoin="round" />
            <circle cx="28" cy="10.5" r="2.8" fill="#ED1C24" />
          </svg>
        );
      case 'INDB':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#9B2428" />
            <path d="M8 22 A10 10 0 0 1 28 22" fill="none" stroke="#F3C668" strokeWidth="3.8" strokeLinecap="round" />
            <circle cx="18" cy="21.5" r="3.4" fill="#FFFFFF" />
          </svg>
        );
      case 'IDFB':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#9C1D26" />
            <rect x="7" y="9" width="22" height="4" rx="1.5" fill="#FFFFFF" />
            <rect x="7" y="16" width="17" height="4" rx="1.5" fill="#FFFFFF" />
            <rect x="7" y="23" width="12" height="4" rx="1.5" fill="#FFFFFF" />
          </svg>
        );
      case 'FDRL':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#004B8D" />
            <rect x="7" y="10" width="22" height="4.2" fill="#FDB913" />
            <rect x="7" y="16.5" width="17" height="4.2" fill="#FFFFFF" />
            <rect x="7" y="23" width="12" height="4.2" fill="#FDB913" />
          </svg>
        );
      case 'BKID':
        return (
          <svg viewBox="0 0 36 36" className="w-full h-full">
            <rect width="36" height="36" fill="#005BAB" />
            <polygon points="18,6 21.4,13.8 29.8,14.5 23.4,20 25.4,28.2 18,23.8 10.6,28.2 12.6,20 6.2,14.5 14.6,13.8" fill="#F37021" />
          </svg>
        );
      default: {
        const fb = FALLBACK_BANK_STYLES[c];
        const tag = fb?.tag || (c ? c.slice(0, 4) : (name || 'BNK').slice(0, 3).toUpperCase());
        const bg = fb?.bg || '#0F766E';
        return (
          <span
            className="w-full h-full flex items-center justify-center text-white font-black tracking-tight"
            style={{ backgroundColor: bg, fontSize: Math.max(9, size * 0.28) }}
          >
            {tag}
          </span>
        );
      }
    }
  };

  return (
    <span
      className="inline-flex items-center justify-center rounded-xl border border-slate-200 overflow-hidden shrink-0 bg-white"
      style={{ width: size, height: size }}
      aria-label={name || code}
    >
      {renderMark()}
    </span>
  );
};
