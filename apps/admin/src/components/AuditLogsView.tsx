import React, { useState } from 'react';
import { Clock, Search } from 'lucide-react';
import type { AuditLogItem } from '../types';

interface AuditLogsViewProps {
  logs: AuditLogItem[];
}

export const AuditLogsView: React.FC<AuditLogsViewProps> = ({ logs }) => {
  const [actionQuery, setActionQuery] = useState('');
  const [targetFilter, setTargetFilter] = useState('ALL');

  const filteredLogs = logs.filter((l) => {
    const mAction =
      !actionQuery.trim() ||
      l.action.toLowerCase().includes(actionQuery.toLowerCase()) ||
      (l.details || '').toLowerCase().includes(actionQuery.toLowerCase()) ||
      (l.actor_id || '').toLowerCase().includes(actionQuery.toLowerCase());
    const mTarget =
      targetFilter === 'ALL' || (l.target_type || '').toUpperCase().includes(targetFilter);
    return mAction && mTarget;
  });

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-xl font-bold text-slate-800">Security & Operational Audit Logs</h2>
          <p className="text-xs text-slate-500 mt-1">
            Immutable system logs tracking administrative actions, approvals, refunds, fraud strikes & ledger adjustments.
          </p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <div className="relative">
            <Search className="w-3.5 h-3.5 text-slate-400 absolute left-2.5 top-2.5" />
            <input
              type="text"
              value={actionQuery}
              onChange={(e) => setActionQuery(e.target.value)}
              placeholder="Filter action / actor / details..."
              className="text-xs pl-8 pr-3 py-1.5 rounded-lg border border-slate-200 bg-white"
            />
          </div>
          <select
            value={targetFilter}
            onChange={(e) => setTargetFilter(e.target.value)}
            className="text-xs px-2.5 py-1.5 rounded-lg border border-slate-200 bg-white font-bold"
          >
            <option value="ALL">All Entities</option>
            <option value="ORDER">Orders</option>
            <option value="RETURN">Returns</option>
            <option value="REFUND">Refunds</option>
            <option value="USER">Users / Fraud</option>
            <option value="LEDGER">Settlements / Payouts</option>
          </select>
          <span className="text-xs font-semibold px-2.5 py-1 bg-slate-100 text-slate-700 rounded border border-slate-200">
            Showing {filteredLogs.length} / {logs.length}
          </span>
        </div>
      </div>

      <div className="bg-white rounded-xl shadow-xs border border-slate-200 overflow-hidden">
        {filteredLogs.length === 0 ? (
          <div className="p-8 text-center text-slate-400 text-xs">
            No audit events matching filters.
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead className="bg-slate-50 border-b border-slate-200 text-xs font-semibold text-slate-600 uppercase tracking-wider">
                <tr>
                  <th className="py-3 px-4">Timestamp</th>
                  <th className="py-3 px-4">Action</th>
                  <th className="py-3 px-4">Actor (Role & ID)</th>
                  <th className="py-3 px-4">Target Entity</th>
                  <th className="py-3 px-4">Details</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {filteredLogs.map((log) => (
                  <tr key={log.id} className="hover:bg-slate-50/80 transition-colors">
                    <td className="py-3.5 px-4 text-xs text-slate-500 whitespace-nowrap flex items-center gap-1.5">
                      <Clock className="w-3.5 h-3.5 text-slate-400" />
                      {log.created_at
                        ? new Date(log.created_at).toLocaleString('en-IN', {
                            timeZone: 'Asia/Kolkata',
                          })
                        : 'Recent'}
                    </td>
                    <td className="py-3.5 px-4 font-mono text-xs font-bold text-slate-800">
                      <span className="bg-slate-100 px-2 py-0.5 rounded border border-slate-300">
                        {log.action}
                      </span>
                    </td>
                    <td className="py-3.5 px-4">
                      <span className="text-xs font-semibold px-2 py-0.5 rounded-full bg-emerald-50 text-emerald-700 border border-emerald-200">
                        {log.actor_role || 'SYSTEM'}
                      </span>
                      {log.actor_id && (
                        <div className="text-[10px] font-mono text-slate-400 mt-0.5">{log.actor_id}</div>
                      )}
                    </td>
                    <td className="py-3.5 px-4 text-xs text-slate-600">
                      {log.target_type} ({log.target_id})
                    </td>
                    <td className="py-3.5 px-4 text-xs text-slate-700 max-w-md truncate" title={log.details}>
                      {log.details || '—'}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </div>
  );
};
