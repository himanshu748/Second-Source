/// Analytical fact row per CrunchCo purchase order, joining SC.Data.PurchaseOrder
/// with SC.Data.SupplyShipment for the SupplierReliability DeepSee Cube & SCO KPIs.
Class SecondSource.Data.SupplierReceiptFact Extends %Persistent
{

Property OrderId As %String(MAXLEN = 80) [ Required ];

Property SupplierId As %String(MAXLEN = 40) [ Required ];

Property SupplierName As %String(MAXLEN = 120);

Property SupplierType As %String(MAXLEN = 40);

Property Status As %String(MAXLEN = 40);

Property RequestedDeliveryDate As %String(MAXLEN = 20);

Property ActualDeliveryDate As %String(MAXLEN = 20);

Property OrderValueUSD As %Numeric(SCALE = 2);

Property IsDelivered As %Integer;

Property IsOnTime As %Integer;

Property IsLate As %Integer;

Property IsOpenPastDue As %Integer;

Property DelayDays As %Integer;

Property OpenRiskValueUSD As %Numeric(SCALE = 2);

Index OrderIdIdx On OrderId [ Unique ];

Index SupplierIdx On SupplierId;

}
