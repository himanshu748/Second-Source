/// Analytical fact row per CrunchCo sales order line, powering the WarehouseHealth
/// DeepSee Cube & SCO Business KPIs (late sales orders, revenue by product).
Class SecondSource.Data.WarehouseOrderFact Extends %Persistent
{

Property LineId As %String(MAXLEN = 100) [ Required ];

Property OrderId As %String(MAXLEN = 80) [ Required ];

Property CustomerId As %String(MAXLEN = 40);

Property ProductId As %String(MAXLEN = 40) [ Required ];

Property ProductName As %String(MAXLEN = 120);

Property ProductFamily As %String(MAXLEN = 60);

Property OrderStatus As %String(MAXLEN = 40);

Property Quantity As %Numeric(SCALE = 2);

Property LineRevenueUSD As %Numeric(SCALE = 2);

Property IsLateSalesOrder As %Integer;

Index LineIdIdx On LineId [ Unique ];

Index ProductIdx On ProductId;

}
