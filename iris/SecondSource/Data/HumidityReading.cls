/// Hourly outdoor humidity forecast reading for CrunchCo's warehouse location.
/// Inherits DPI-I-393 transient TTL behavior (12h default) so stale weather polls expire automatically.
Class SecondSource.Data.HumidityReading Extends SecondSource.Transient.Persistent
{

Parameter TRANSIENTRULE = "12h";

Property LocationId As %String(MAXLEN = 40) [ Required ];

Property ForecastHourUTC As %String(MAXLEN = 40) [ Required ];

Property RelativeHumidityPct As %Numeric(SCALE = 1);

Property TemperatureC As %Numeric(SCALE = 1);

Property IsHighRisk As %Integer;

Property DataSource As %String(MAXLEN = 80);

Index LocHourIdx On (LocationId, ForecastHourUTC) [ Unique ];

}
