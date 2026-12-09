// Turns the zones declared in zones.nix into DNSControl domains.
// flake-parts/dns/default.nix prepends `var ZONES = {...};` from that file.

var REG_NONE = NewRegistrar("none");
var DSP_CLOUDFLARE = NewDnsProvider("cloudflare");

// Arguments of each record type after the name, in DNSControl's order.
var RECORD_FIELDS = {
  A: ["target"],
  AAAA: ["target"],
  ALIAS: ["target"],
  CNAME: ["target"],
  NS: ["target"],
  TXT: ["target"],
  MX: ["priority", "target"],
  SRV: ["priority", "weight", "port", "target"],
  CAA: ["tag", "target"],
};
var BUILDERS = {
  A: A,
  AAAA: AAAA,
  ALIAS: ALIAS,
  CNAME: CNAME,
  NS: NS,
  TXT: TXT,
  MX: MX,
  SRV: SRV,
  CAA: CAA,
};
// Record types Cloudflare can proxy.
var PROXIABLE = { A: true, AAAA: true, ALIAS: true, CNAME: true };

function fail(zoneName, rec, message) {
  throw new Error(zoneName + ": " + JSON.stringify(rec) + ": " + message);
}

function buildRecord(zoneName, rec) {
  var fields = RECORD_FIELDS[rec.type];
  if (!fields) fail(zoneName, rec, "unsupported record type " + rec.type);
  if (typeof rec.name !== "string") fail(zoneName, rec, "missing name");

  var allowed = { type: true, name: true, ttl: true };
  if (PROXIABLE[rec.type]) allowed.proxied = true;
  if (rec.type === "CAA") allowed.flag = true;
  var args = [rec.name];
  for (var i = 0; i < fields.length; i++) {
    allowed[fields[i]] = true;
    if (rec[fields[i]] === undefined) fail(zoneName, rec, "missing " + fields[i]);
    args.push(rec[fields[i]]);
  }
  for (var key in rec) {
    if (!allowed[key]) fail(zoneName, rec, "unknown field " + key);
  }

  if (rec.proxied !== undefined && typeof rec.proxied !== "boolean") {
    fail(zoneName, rec, "proxied must be true or false");
  }
  // Cloudflare always uses its automatic TTL for proxied records.
  if (rec.proxied && rec.ttl !== undefined) fail(zoneName, rec, "proxied records cannot set ttl");
  if (rec.ttl !== undefined) args.push(TTL(rec.ttl));
  if (rec.flag !== undefined) {
    if (rec.flag !== (rec.flag & 255)) fail(zoneName, rec, "flag must be 0-255");
    // DNSControl's helper behind CAA_CRITICAL (which is flag 128).
    args.push(makeCAAFlag(rec.flag));
  }
  if (PROXIABLE[rec.type]) args.push(rec.proxied ? CF_PROXY_ON : CF_PROXY_OFF);
  return BUILDERS[rec.type].apply(null, args);
}

for (var zoneName in ZONES) {
  var zone = ZONES[zoneName];
  // TTL 1 is Cloudflare's "auto".
  var modifiers = [zoneName, REG_NONE, DnsProvider(DSP_CLOUDFLARE), DefaultTTL(1)];
  if (!zone.deleteUnmanaged) modifiers.push(NO_PURGE);
  var ignores = zone.ignore || [];
  for (var j = 0; j < ignores.length; j++) {
    modifiers.push(IGNORE(ignores[j].name, ignores[j].type || "*", ignores[j].target || "*"));
  }
  var records = zone.records || [];
  for (var k = 0; k < records.length; k++) {
    modifiers.push(buildRecord(zoneName, records[k]));
  }
  D.apply(null, modifiers);
}
