/* FixNaija · group agent drive helpers (groups.html, group.html, admin.html)
   FXGroups.slug(value)  → 'paa-fix-naija'   (the group's web address part)
   FXGroups.path(value)  → '/groups/paa-fix-naija'
   FXGroups.list()       → Promise<[{ value, label }]>  every active group on the
                           registration form ("New Registration" left out), managed
                           at /form-options; falls back to the built-in list.
   FXGroups.national()   → Promise<{ total_pus, covered_pus, … } | null>  national counts
   FXGroups.stats()      → Promise<[{ group_name, members, agents, … }] | null>
                           counts only, from group_drive_stats() in
                           database/supabase_group_agent_drive_setup.sql
                           (null if that has not been run yet).                    */
(function () {
  'use strict';
  var SUPABASE_URL = 'https://bcdscsjqiqnzsthntutb.supabase.co';
  var KEY = 'sb_publishable_Cpkk6K0Xyt5GNVXTiur2mA_myhkpiti';
  var H = { 'Content-Type': 'application/json', 'apikey': KEY };
  var SITE = 'https://www.fixnaijamovement.com.ng';

  // same list as register.html / protect-the-vote.html, used only if the live list can't load
  var FALLBACK = ['PAA FIX NAIJA', 'BENUE ARISE FOR PAA', 'IBBN – EL BUBA', 'New Green Congress (NGC)',
    'United for Adewole Progress 2027', 'Prince Adewole Adebayo Grassroots Movement (PAAGM)',
    'Dominion Force Association of Nigeria', '19 Northern Stars', 'RESURRECTION PRAYING MOTHER OF NATION',
    'YOWICAN', 'GREAT NIGERIA AMBASSADORS', 'MISSIONARIES GRASSROOTS SUPPORT FOR NIGERIA',
    'NATIONAL KINGDOM VANGUARD', 'CAMPUS ACTION FOR NIGERIA', 'MOVEMENT FOR PROGRESSIVE NIGERIA',
    'NIGERIA INTERCESSORS MOVEMENT', 'Muslims Mobilisation Group', 'SOUTH SOUTH COALITION FOR ADEBAYO',
    'SOUTH EAST FOR GOOD GOVERNANCE', 'SOUTH WEST ALLIANCE FOR PROGRESS', 'EASTERN BLOC FOR DEMOCRACY',
    'NEW NIGERIA MOVEMENT OF SOUTH SOUTH REGION', 'NORTH WEST YOUTH MOVEMENT FOR ADEWOLE',
    'AGENDA FOR PROGRESSIVE NIGERIA', 'ASSOCIATION FOR BETTER NIGERIA', 'PROJECT-7000',
    'AFENIFERE NATIONAL YOUTH COUNCIL (ANYC)', 'KANO DEMOCRACY COALITION OF FULANI (IDC -FULANI)',
    'NORTHERN COALITION NETWORK (NCN)', 'SOCIAL MEDIA AWARENESS AMS PROMOTION DEVELOPMENT ASSOCIATION (SMAPDA)',
    'SOUTHERN NIGERIA FOR ADEBAYO', 'SOUTH EAST FOR DEMOCRACY', 'COCIN - Church of Christ in Nations',
    'ECWA - (Evangelical Church Winning All)', 'NKST - (Nongo u Kristu u I Ser u Sha Tar)',
    'ERCC - (Evangelical Reformed Church of Christ)', 'CRCN - (Christian Reformed Church of Nigeria)',
    'WESTERN REGION COALITION FOR ADEBAYO', 'NUMAN FEDERATION CARNIVAL TROUPES', 'GREAT NIGERIA MOVEMENT',
    'AbegShift4PAA2027', 'HEKAN (United Church of Christ in Nigeria, UCCN)',
    'GOOD GOVERNANCE FOR THE PEOPLE SUPPORT GROUP', 'SOLIDARITY GRASSROOT MOVEMENT FOR PAA'];

  function slug(v) {
    return String(v || '').normalize('NFD').replace(/[̀-ͯ]/g, '')
      .toLowerCase().replace(/&/g, ' and ').replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '')
      .slice(0, 80).replace(/-+$/, '');
  }
  function path(v) { return '/groups/' + slug(v); }

  var listP = null;
  function list() {
    if (listP) return listP;
    listP = (function () {
      var q = new URLSearchParams({ select: 'value,label,sort_order', field: 'eq.group_name', active: 'eq.true', order: 'sort_order.asc,label.asc' });
      return fetch(SUPABASE_URL + '/rest/v1/form_options?' + q, { headers: H })
        .then(function (r) { if (!r.ok) throw new Error('groups ' + r.status); return r.json(); })
        .then(function (rows) {
          if (!Array.isArray(rows) || !rows.length) throw new Error('no groups');
          return rows.map(function (o) { return { value: o.value, label: o.label || o.value }; });
        })
        .catch(function (e) {
          console.warn('[FixNaija groups] Using built-in group list:', e);
          return FALLBACK.map(function (g) { return { value: g, label: g }; });
        })
        .then(function (rows) { return rows.filter(function (g) { return g.value !== 'New Registration'; }); });
    })();
    return listP;
  }

  function stats() {
    return fetch(SUPABASE_URL + '/rest/v1/rpc/group_drive_stats', { method: 'POST', headers: H, body: '{}' })
      .then(function (r) { if (!r.ok) throw new Error('stats ' + r.status); return r.json(); })
      .then(function (rows) {
        return (rows || []).map(function (r) {
          ['members', 'agents', 'agents_7_days', 'pus_covered', 'wards_covered', 'lgas_covered', 'states_covered', 'recruiters', 'pus_in_wards', 'empty_pus_in_wards']
            .forEach(function (k) { r[k] = Number(r[k]) || 0; });
          return r;
        });
      })
      .catch(function (e) { console.warn('[FixNaija groups] Counts not available yet:', e); return null; });
  }

  // national counts (pu_coverage_summary in database/supabase_one_agent_per_unit.sql); null if not set up
  function national() {
    return fetch(SUPABASE_URL + '/rest/v1/rpc/pu_coverage_summary', { method: 'POST', headers: H, body: '{}' })
      .then(function (r) { if (!r.ok) throw new Error('national ' + r.status); return r.json(); })
      .then(function (rows) {
        var r = Array.isArray(rows) ? rows[0] : rows; if (!r) return null;
        Object.keys(r).forEach(function (k) { r[k] = Number(r[k]) || 0; });
        return r.total_pus ? r : null;
      })
      .catch(function (e) { console.warn('[FixNaija groups] National counts not available yet:', e); return null; });
  }

  function fmt(n) { return Number(n || 0).toLocaleString('en-NG'); }

  window.FXGroups = { SUPABASE_URL: SUPABASE_URL, KEY: KEY, H: H, SITE: SITE, FALLBACK: FALLBACK, slug: slug, path: path, list: list, stats: stats, national: national, fmt: fmt };
})();
