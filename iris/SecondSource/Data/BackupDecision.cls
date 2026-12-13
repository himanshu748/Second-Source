/// Persisted emergency backup purchase order decision committed by Sam from Second-Source.
Class SecondSource.Data.BackupDecision Extends %Persistent
{

Property DecisionId As %String(MAXLEN = 60) [ Required ];

Property CreatedAtUTC As %TimeStamp;

Property QuoteId As %String(MAXLEN = 40) [ Required ];

Property BackupSupplierId As %String(MAXLEN = 40) [ Required ];

Property BackupSupplierName As %String(MAXLEN = 120);

Property ProductId As %String(MAXLEN = 40) [ Required ];

Property ProductName As %String(MAXLEN = 120);

Property OrderQuantity As %Integer;

Property TotalCostUSD As %Numeric(SCALE = 2);

Property RevenueProtectedUSD As %Numeric(SCALE = 2);

Property LeadTimeHours As %Integer;

Property MoistureSafePack As %Boolean;

Property LinkedIssueId As %String(MAXLEN = 40);

Property Status As %String(MAXLEN = 30);

Property Notes As %String(MAXLEN = 400);

Index DecisionIdIdx On DecisionId [ Unique ];

}
