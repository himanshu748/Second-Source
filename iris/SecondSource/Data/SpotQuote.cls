/// Emergency secondary-supplier spot quote.
/// Inherits DPI-I-393 transient TTL behavior so expired backup offers never mislead procurement decisions.
Class SecondSource.Data.SpotQuote Extends SecondSource.Transient.Persistent
{

Parameter TRANSIENTRULE = "24h";

Property QuoteId As %String(MAXLEN = 40) [ Required ];

Property BackupSupplierId As %String(MAXLEN = 40) [ Required ];

Property BackupSupplierName As %String(MAXLEN = 120) [ Required ];

Property Region As %String(MAXLEN = 80);

Property ProductId As %String(MAXLEN = 40) [ Required ];

Property ProductName As %String(MAXLEN = 120);

Property UnitPriceUSD As %Numeric(SCALE = 2);

Property RushFreightUSD As %Numeric(SCALE = 2);

Property MoqUnits As %Integer;

Property MaxCapacityUnits As %Integer;

Property LeadTimeHours As %Integer;

Property ReliabilityPct As %Numeric(SCALE = 1);

Property MoistureSafePack As %Boolean;

Property ContactChannel As %String(MAXLEN = 120);

Index QuoteIdIdx On QuoteId [ Unique ];

Index ProductIdx On ProductId;

}
