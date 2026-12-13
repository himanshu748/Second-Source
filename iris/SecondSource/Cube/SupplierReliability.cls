/// InterSystems IRIS Analytics Cube for Task 1: Supplier On-Time Delivery & Late Exposure.
Class SecondSource.Cube.SupplierReliability Extends %DeepSee.CubeDefinition [ DependsOn = SecondSource.Data.SupplierReceiptFact ]
{

Parameter DOMAIN = "SecondSource";

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="SecondSourceSupplierReliability"
      displayName="Second-Source Supplier Reliability"
      sourceClass="SecondSource.Data.SupplierReceiptFact"
      nullReplacement="Unknown"
      countMeasureName="TotalOrders">
  <dimension name="Supplier" hasAll="true" allDisplayName="All Suppliers">
    <hierarchy name="H1">
      <level name="SupplierId" sourceProperty="SupplierId" />
      <level name="SupplierName" sourceProperty="SupplierName" />
    </hierarchy>
  </dimension>
  <dimension name="SupplierType" hasAll="true">
    <hierarchy name="H1">
      <level name="Type" sourceProperty="SupplierType" />
    </hierarchy>
  </dimension>
  <measure name="DeliveredCount" sourceProperty="IsDelivered" aggregate="SUM" />
  <measure name="OnTimeCount" sourceProperty="IsOnTime" aggregate="SUM" />
  <measure name="LateCount" sourceProperty="IsLate" aggregate="SUM" />
  <measure name="OpenPastDueCount" sourceProperty="IsOpenPastDue" aggregate="SUM" />
  <measure name="DelayDaysSum" sourceProperty="DelayDays" aggregate="SUM" />
  <measure name="OpenRiskValue" sourceProperty="OpenRiskValueUSD" aggregate="SUM" formatString="#,##0.00" />
  <calculatedMember name="OnTimePct"
                    dimension="Measures"
                    valueExpression="IIF([Measures].[DeliveredCount]=0,0,100*[Measures].[OnTimeCount]/[Measures].[DeliveredCount])"
                    formatString="#,##0.0" />
  <calculatedMember name="AvgLateDays"
                    dimension="Measures"
                    valueExpression="IIF([Measures].[LateCount]=0,0,[Measures].[DelayDaysSum]/[Measures].[LateCount])"
                    formatString="#,##0.0" />
</cube>
}

}
