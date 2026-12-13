/// Reusable transient persistent base class implementing InterSystems Community Idea DPI-I-393
/// ("Transient data": https://ideas.intersystems.com/ideas/DPI-I-393).
/// Subclasses set Parameter TRANSIENTRULE (e.g. "24h", "1h:30m", "45s", "2d:12h")
/// and optionally override TransientRule per record. Expired rows are automatically
/// dropped by SecondSource.Transient.PurgeTask or on-demand via PurgeExpired().
Class SecondSource.Transient.Persistent Extends %Persistent [ Abstract ]
{

/// Default TTL rule for records in this transient class (supports d, h, m, s combined with ':')
Parameter TRANSIENTRULE = "24h";

Property TransientRule As %String(MAXLEN = 40);

Property CreatedAtUTC As %TimeStamp;

Property ExpiresAtUTC As %TimeStamp;

Index ExpiresAtIdx On ExpiresAtUTC;

/// Parse a DPI-I-393 transient rule such as "1h:10m", "24h", "30s", or "2d:6h" into seconds.
ClassMethod ParseRuleSeconds(rule As %String) As %Integer [ Language = python ]
{
    import re
    if not rule:
        return 86400
    total = 0
    units = {"d": 86400, "h": 3600, "m": 60, "s": 1}
    tokens = [t.strip().lower() for t in str(rule).split(":") if t.strip()]
    if not tokens:
        raise ValueError(f"Empty TRANSIENTRULE: {rule!r}")
    for tok in tokens:
        m = re.fullmatch(r"(\d+)([dhms])", tok)
        if not m:
            raise ValueError(f"Invalid TRANSIENTRULE token: {tok!r} in {rule!r}")
        total += int(m.group(1)) * units[m.group(2)]
    if total <= 0:
        raise ValueError(f"TRANSIENTRULE must be > 0 seconds: {rule!r}")
    return total
}

ClassMethod ComputeTimestamps(rule As %String) As %String [ Language = python ]
{
    from datetime import datetime, timedelta, timezone
    import iris
    secs = iris.cls("SecondSource.Transient.Persistent").ParseRuleSeconds(rule)
    now = datetime.now(timezone.utc)
    exp = now + timedelta(seconds=secs)
    return now.strftime("%Y-%m-%d %H:%M:%S") + "|" + exp.strftime("%Y-%m-%d %H:%M:%S")
}

Method %OnBeforeSave(insert As %Boolean) As %Status [ Private, ServerOnly = 1 ]
{
    Set sc = $$$OK
    Try {
        If ..TransientRule = "" {
            Set ..TransientRule = ..#TRANSIENTRULE
        }
        If insert || (..ExpiresAtUTC = "") {
            Set pair = ..ComputeTimestamps(..TransientRule)
            If ..CreatedAtUTC = "" {
                Set ..CreatedAtUTC = $piece(pair, "|", 1)
            }
            Set ..ExpiresAtUTC = $piece(pair, "|", 2)
        }
    } Catch err {
        Set sc = err.AsStatus()
    }
    Quit sc
}

/// Drop all expired rows from this transient class and return the deleted row count.
ClassMethod PurgeExpired() As %Integer
{
    Quit ..PurgeExpiredForClass($classname())
}

ClassMethod PurgeExpiredForClass(className As %String) As %Integer [ Language = python ]
{
    from datetime import datetime, timezone
    import iris
    now_utc = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
    cdef = iris.cls("%Dictionary.CompiledClass")._OpenId(className)
    if cdef is None:
        return 0
    schema = cdef.SqlSchemaName
    table = cdef.SqlTableName
    if not schema or not table:
        return 0
    full_table = f"{schema}.{table}"
    stmt = iris.sql.prepare(f"SELECT ID FROM {full_table} WHERE ExpiresAtUTC IS NOT NULL AND ExpiresAtUTC <= ?")
    rs = stmt.execute(now_utc)
    ids = [row[0] for row in rs]
    deleted = 0
    cls_ref = iris.cls(className)
    for row_id in ids:
        sc = cls_ref._DeleteId(row_id)
        if iris.system.Status.IsOK(sc):
            deleted += 1
    return deleted
}

/// Purge all subclasses of SecondSource.Transient.Persistent in the current namespace.
ClassMethod PurgeAllSubclasses() As %String [ Language = python ]
{
    import json
    import iris
    rs = iris.sql.exec(
        "SELECT Name FROM %Dictionary.ClassDefinition "
        "WHERE Super LIKE '%SecondSource.Transient.Persistent%' AND Abstract = 0"
    )
    summary = {}
    total = 0
    for row in rs:
        cname = row[0]
        cnt = iris.cls("SecondSource.Transient.Persistent").PurgeExpiredForClass(cname)
        summary[cname] = int(cnt)
        total += int(cnt)
    return json.dumps({"totalDeleted": total, "byClass": summary})
}

}
