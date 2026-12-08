import React, { useState } from 'react';
import {
  HelpCircle,
  Package,
  Layers,
  AlertCircle,
  CalendarCheck,
  CreditCard,
  ChevronDown,
  Sparkles,
} from 'lucide-react';

interface VendorFaqProps {
  lang?: 'en' | 'hi';
}

interface FaqItem {
  id: number;
  icon: React.ComponentType<{ className?: string }>;
  qEn: string;
  qHi: string;
  aEn: string;
  aHi: string;
  highlight?: boolean;
}

const vendorFaqs: FaqItem[] = [
  {
    id: 1,
    icon: Layers,
    qEn: 'How do I update shop inventory & daily stocks?',
    qHi: 'दुकान इन्वेंटरी और दैनिक स्टॉक को कैसे अपडेट करें?',
    aEn: 'Regularly update your item availability and quantities in the "Inventory" tab. When fresh dairy, produce, or packaged groceries arrive each morning, toggle them "IN STOCK" so village customers can place instant orders.',
    aHi: 'अपनी "इन्वेंटरी" टैब में वस्तुओं की उपलब्धता और मात्रा को नियमित रूप से अपडेट करें। जब हर सुबह ताजा डेयरी, सब्जियां या किराने का सामान आए, तो उन्हें "IN STOCK" चालू करें ताकि ग्रामीण ग्राहक तुरंत ऑर्डर दे सकें।',
  },
  {
    id: 2,
    icon: Package,
    qEn: 'What are the packaging guidelines for safe rural transit?',
    qHi: 'ग्रामीण रास्तों पर सुरक्षित डिलीवरी के लिए पैकेजिंग निर्देश क्या हैं?',
    aEn: 'Always double-bag liquid items like milk pouches, mustard oil bottles, and ghee jars. Use sturdy paper or cloth bags for heavy grains, pulses, and flours to avoid tearing or spillage over unpaved village roads.',
    aHi: 'दूध के पैकेट, सरसों के तेल की बोतलें और घी के डिब्बे जैसी तरल वस्तुओं को हमेशा डबल बैग में पैक करें। पक्की/कच्ची ग्रामीण सड़कों पर फटने या गिरने से बचाने के लिए भारी दालों और आटे के लिए मजबूत बैग का उपयोग करें।',
  },
  {
    id: 3,
    icon: AlertCircle,
    qEn: 'How should I manage out-of-stock items during rush hours?',
    qHi: 'भीड़ के समय सामान खत्म हो जाने पर क्या करें?',
    aEn: 'If any product sells out in your physical shop, immediately toggle its switch to "OUT OF STOCK" in the Dukaan app. This prevents unfulfillable customer orders, avoids cancellation penalties, and protects your merchant rating.',
    aHi: 'अगर आपकी दुकान में कोई सामान खत्म हो जाए, तो तुरंत दुकान ऐप में उसका बटन "OUT OF STOCK" कर दें। इससे ग्राहक गलत ऑर्डर नहीं देंगे और आपकी दुकान की रेटिंग अच्छी रहेगी।',
  },
  {
    id: 4,
    icon: CalendarCheck,
    qEn: 'What is the payout settlement schedule?',
    qHi: 'बैंक या UPI में पैसे कब और कैसे आते हैं?',
    aEn: 'All completed order earnings clear after 2 days (48 hours) from delivery (provided no open return dispute) and are paid out by Super Admin directly to your verified bank account or UPI ID with 0% platform commission.',
    aHi: 'हर पूरे ऑर्डर की कमाई डिलीवरी के 2 दिन (48 घंटे) बाद (यदि कोई रिटर्न विवाद न हो) पेआउट के लिए तैयार हो जाती है। एडमिन 0% कमीशन के साथ सीधे आपके बैंक या UPI में पैसे भेजते हैं।',
  },
  {
    id: 5,
    icon: CreditCard,
    qEn: 'What are the deductions on Razorpay online orders vs COD?',
    qHi: 'ऑनलाइन ऑर्डर और COD पर क्या कटौती होती है?',
    aEn: 'For successful Razorpay online orders only, 2% of your original product price plus 18% GST on that 2% processing fee (e.g., ₹2.00 + ₹0.36 GST = ₹2.36 per ₹100) is deducted. Cash on Delivery (COD) orders have ₹0.00 Razorpay deduction, so you receive 100% of your product price.',
    aHi: 'सिर्फ़ सफल Razorpay ऑनलाइन ऑर्डर पर आपके मूल दाम का 2% + उस पर 18% GST (जैसे ₹100 पर ₹2.36) कटता है। COD (नकद) ऑर्डर पर ₹0 कटता है, यानी पूरा दाम आपको मिलता है।',
    highlight: true,
  },
];

export const VendorFaq: React.FC<VendorFaqProps> = ({ lang = 'en' }) => {
  const [openId, setOpenId] = useState<number | null>(5); // Open point 5 by default for clarity

  const toggle = (id: number) => {
    setOpenId((prev) => (prev === id ? null : id));
  };

  return (
    <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
      {/* Header */}
      <div className="p-4 sm:p-5 border-b border-slate-100 bg-gradient-to-r from-emerald-50 via-teal-50/50 to-white flex items-center justify-between">
        <div className="flex items-center space-x-3">
          <div className="w-9 h-9 rounded-xl bg-emerald-600 text-white flex items-center justify-center shadow-xs">
            <HelpCircle className="w-5 h-5" />
          </div>
          <div>
            <h3 className="text-sm font-extrabold text-slate-900 flex items-center space-x-2">
              <span>{lang === 'hi' ? 'दुकानदार मदद और आम सवाल-जवाब' : 'Merchant Operations & FAQ'}</span>
              <span className="text-[10px] font-bold text-emerald-700 bg-emerald-100/70 px-2 py-0.5 rounded-full flex items-center gap-1">
                <Sparkles className="w-3 h-3" />
                5 Points
              </span>
            </h3>
            <p className="text-xs text-slate-500 mt-0.5">
              {lang === 'hi'
                ? 'स्टॉक अपडेट, सुरक्षित पैकिंग और 2-दिन (48 घंटे) बैंक पेमेंट के नियम'
                : 'Key guidelines on inventory, rural packaging, and 2-day (48h) payment settlements'}
            </p>
          </div>
        </div>
      </div>

      {/* Accordion List */}
      <div className="divide-y divide-slate-100">
        {vendorFaqs.map((faq) => {
          const isOpen = openId === faq.id;
          const IconComponent = faq.icon;
          return (
            <div
              key={faq.id}
              className={`transition-colors ${faq.highlight ? 'bg-emerald-50/40' : 'hover:bg-slate-50/60'}`}
            >
              <button
                type="button"
                onClick={() => toggle(faq.id)}
                className="w-full p-4 sm:p-4.5 text-left flex items-start justify-between gap-3 focus:outline-none"
              >
                <div className="flex items-start space-x-3">
                  <div
                    className={`w-7 h-7 rounded-lg shrink-0 flex items-center justify-center mt-0.5 ${
                      faq.highlight
                        ? 'bg-emerald-600 text-white shadow-xs'
                        : 'bg-slate-100 text-slate-600'
                    }`}
                  >
                    <IconComponent className="w-4 h-4" />
                  </div>
                  <div>
                    <div className="flex items-center space-x-2">
                      <span className="text-[11px] font-mono font-bold text-slate-400">#{faq.id}</span>
                      <h4 className="text-xs sm:text-sm font-bold text-slate-900">
                        {lang === 'hi' ? faq.qHi : faq.qEn}
                      </h4>
                    </div>
                    {faq.highlight && (
                      <span className="inline-block mt-1 text-[10px] font-extrabold text-emerald-800 bg-emerald-100 px-2 py-0.2 rounded">
                        {lang === 'hi' ? 'ऑनलाइन भुगतान स्पष्टीकरण' : 'Online Payout Explanation'}
                      </span>
                    )}
                  </div>
                </div>

                <div
                  className={`w-6 h-6 rounded-full flex items-center justify-center shrink-0 transition-transform duration-200 ${
                    isOpen ? 'rotate-180 bg-slate-200/80' : 'bg-slate-100'
                  }`}
                >
                  <ChevronDown className="w-3.5 h-3.5 text-slate-600" />
                </div>
              </button>

              {isOpen && (
                <div className="px-4 pb-4 sm:px-14 sm:pb-4.5 text-xs text-slate-700 leading-relaxed animate-in fade-in duration-150">
                  <div className="p-3 rounded-xl bg-white border border-slate-200 shadow-2xs">
                    <p>{lang === 'hi' ? faq.aHi : faq.aEn}</p>
                  </div>
                </div>
              )}
            </div>
          );
        })}
      </div>
    </div>
  );
};

export default VendorFaq;
