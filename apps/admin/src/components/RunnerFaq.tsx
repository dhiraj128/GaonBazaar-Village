import React, { useState } from 'react';
import {
  HelpCircle,
  Compass,
  PhoneCall,
  Banknote,
  CalendarCheck,
  CreditCard,
  ChevronDown,
  Sparkles,
} from 'lucide-react';

interface RunnerFaqProps {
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

const runnerFaqs: FaqItem[] = [
  {
    id: 1,
    icon: Compass,
    qEn: 'What is the delivery radius & cluster geofencing rules?',
    qHi: 'डिलीवरी दायरा और क्लस्टर जियोफेंसिंग नियम क्या हैं?',
    aEn: 'Gaon Mitra riders operate within an 8km geofenced rural cluster. Missions are assigned close to your base village to ensure 15–30 minute doorsteps while keeping bike fuel expenditure low.',
    aHi: 'गाँव मित्र राइडर्स 8 किमी के जियोफेंस्ड ग्रामीण क्लस्टर के भीतर काम करते हैं। 15-30 मिनट में डिलीवरी सुनिश्चित करने और बाइक पेट्रोल खर्च को कम रखने के लिए आपके आधार गाँव के करीब के मिशन सौंपे जाते हैं।',
  },
  {
    id: 2,
    icon: PhoneCall,
    qEn: 'How should I handle unreachable customers at the doorstep?',
    qHi: 'अगर घर पर ग्राहक न मिले तो क्या करना चाहिए?',
    aEn: 'If a customer is unreachable, attempt at least 3 phone calls within 5 minutes. If still unavailable, inform your Hub Manager in the app. Never mark any delivery complete without inputting the customer’s secure 4-digit handover OTP.',
    aHi: 'अगर ग्राहक फ़ोन न उठाए, तो 5 मिनट में कम से कम 3 बार कॉल करें। फिर भी बात न हो तो ऐप में हब मैनेजर को बताएं। ग्राहक से 4 अंकों का OTP लिए बिना कभी भी डिलीवरी पूरी न दिखाएं।',
  },
  {
    id: 3,
    icon: Banknote,
    qEn: 'How and when do I deposit daily COD cash at the rural hub?',
    qHi: 'दुकान/ग्राहक से मिला COD कैश हब पर कब और कैसे जमा करें?',
    aEn: 'All cash collected from Cash on Delivery (COD) orders must be deposited at the Muzaffarpur rural operations hub at the end of your shift every evening. The Hub Manager will reconcile your cash collection immediately.',
    aHi: 'कैश ऑन डिलीवरी (COD) ऑर्डर से लिया गया सारा नकद पैसा रोज़ शाम अपनी शिफ्ट खत्म होने पर मुज़फ़्फ़रपुर ग्रामीण हब पर जमा कर दें। हब मैनेजर तुरंत आपके कैश का हिसाब लिख लेंगे।',
  },
  {
    id: 4,
    icon: CalendarCheck,
    qEn: 'When do I receive my delivery earnings in my bank or UPI?',
    qHi: 'मेरी डिलीवरी की कमाई बैंक या UPI में कब आती है?',
    aEn: 'Each completed delivery becomes eligible for manual bank/UPI settlement 2 days (48 hours) after delivery. You can track maturing and ready payouts anytime in your Earnings tab.',
    aHi: 'हर पूरी डिलीवरी के 2 दिन (48 घंटे) बाद वह कमाई बैंक या UPI पेआउट के लिए तैयार हो जाती है। एडमिन आपके खाते में सीधे पैसे भेजते हैं, और आप कमाई टैब में पूरा हिसाब देख सकते हैं।',
  },
  {
    id: 5,
    icon: CreditCard,
    qEn: 'How much do Runners earn per delivery & are Razorpay fees cut?',
    qHi: 'हर डिलीवरी पर राइडर को कितना हिस्सा मिलता है और क्या ऑनलाइन फीस कटती है?',
    aEn: 'Runners earn a straight 80% share of the customer delivery fee on every OTP-verified delivery, with 0% Razorpay gateway deduction on both COD and online orders.',
    aHi: 'हर OTP-सत्यापित डिलीवरी पर राइडर को ग्राहक डिलीवरी चार्ज का सीधा 80% हिस्सा मिलता है। चाहे COD हो या ऑनलाइन ऑर्डर, राइडर के पैसे से 0% (कोई भी) Razorpay या प्लेटफॉर्म कटौती नहीं होती।',
    highlight: true,
  },
];

export const RunnerFaq: React.FC<RunnerFaqProps> = ({ lang = 'en' }) => {
  const [openId, setOpenId] = useState<number | null>(5); // Open point 5 by default

  const toggle = (id: number) => {
    setOpenId((prev) => (prev === id ? null : id));
  };

  return (
    <div className="bg-white rounded-2xl border border-slate-200 shadow-xs overflow-hidden">
      {/* Header */}
      <div className="p-4 sm:p-5 border-b border-slate-100 bg-gradient-to-r from-blue-50 via-indigo-50/50 to-white flex items-center justify-between">
        <div className="flex items-center space-x-3">
          <div className="w-9 h-9 rounded-xl bg-blue-600 text-white flex items-center justify-center shadow-xs">
            <HelpCircle className="w-5 h-5" />
          </div>
          <div>
            <h3 className="text-sm font-extrabold text-slate-900 flex items-center space-x-2">
              <span>{lang === 'hi' ? 'राइडर मदद और आम सवाल-जवाब' : 'Runner Operations & FAQ'}</span>
              <span className="text-[10px] font-bold text-blue-700 bg-blue-100/70 px-2 py-0.5 rounded-full flex items-center gap-1">
                <Sparkles className="w-3 h-3" />
                5 Points
              </span>
            </h3>
            <p className="text-xs text-slate-500 mt-0.5">
              {lang === 'hi'
                ? 'डिलीवरी दायरा, COD कैश जमा और 2-दिन (48 घंटे) बैंक पेमेंट के नियम'
                : 'Key guidelines on cluster delivery, COD deposits, and 2-day (48h) payouts'}
            </p>
          </div>
        </div>
      </div>

      {/* Accordion List */}
      <div className="divide-y divide-slate-100">
        {runnerFaqs.map((faq) => {
          const isOpen = openId === faq.id;
          const IconComponent = faq.icon;
          return (
            <div
              key={faq.id}
              className={`transition-colors ${faq.highlight ? 'bg-blue-50/40' : 'hover:bg-slate-50/60'}`}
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
                        ? 'bg-blue-600 text-white shadow-xs'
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
                      <span className="inline-block mt-1 text-[10px] font-extrabold text-blue-800 bg-blue-100 px-2 py-0.2 rounded">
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

export default RunnerFaq;
