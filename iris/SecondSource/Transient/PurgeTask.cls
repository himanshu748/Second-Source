/// Scheduled IRIS Task Manager job for DPI-I-393 ("Transient data") that
/// periodically sweeps all SecondSource.Transient.Persistent subclasses.
Class SecondSource.Transient.PurgeTask Extends %SYS.Task.Definition
{

Parameter TaskName = "SecondSource Transient TTL Purge (DPI-I-393)";

Method OnTask() As %Status
{
    Set sc = $$$OK
    Try {
        Set summary = ##class(SecondSource.Transient.Persistent).PurgeAllSubclasses()
        Set ^SecondSource("transient", "lastPurgeUTC") = $zdatetime($ztimestamp, 3, 1)
        Set ^SecondSource("transient", "lastPurgeSummary") = summary
        // Only the explicitly enabled public rehearsal reissues synthetic CSV quotes.
        // The generic TTL feature still purges independently of this demo refill.
        If $Get(^SecondSource("demo", "refreshSpotQuotes")) Do ##class(SecondSource.Setup).EnsureActiveSpotQuotes(1)
    } Catch err {
        Set sc = err.AsStatus()
    }
    Quit sc
}

/// Idempotently register the scheduled purge task in IRIS Task Manager.
ClassMethod EnsureScheduled() As %Status
{
    Set sc = $$$OK
    Try {
        Set sql = "SELECT ID FROM %SYS.Task WHERE Name = 'SecondSource Transient TTL Purge (DPI-I-393)'"
        Set rs = ##class(%SQL.Statement).%ExecDirect(, sql)
        If 'rs.%Next() {
            Set task = ##class(%SYS.Task).%New()
            Set task.Name = "SecondSource Transient TTL Purge (DPI-I-393)"
            Set task.Description = "Drops expired rows from SecondSource.Transient.Persistent subclasses (Community Idea DPI-I-393)."
            Set task.NameSpace = "SC"
            Set task.TaskClass = "SecondSource.Transient.PurgeTask"
            Set task.RunAsUser = "_SYSTEM"
            Set task.TimePeriod = 0
            Set task.TimePeriodEvery = 1
            Set task.DailyFrequency = 1
            Set task.DailyFrequencyTime = 0
            Set task.DailyIncrement = 15
            Set task.DailyStartTime = 0
            Set task.DailyEndTime = 86399
            Set sc = task.%Save()
        }
    } Catch err {
        Set sc = err.AsStatus()
    }
    Quit sc
}

}
