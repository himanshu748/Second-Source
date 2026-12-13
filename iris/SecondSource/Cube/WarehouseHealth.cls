/// InterSystems IRIS Analytics Cube for Task 4: Warehouse Revenue & Late Sales Orders.
Class SecondSource.Cube.WarehouseHealth Extends %DeepSee.CubeDefinition [ DependsOn = SecondSource.Data.WarehouseOrderFact ]
{

Parameter DOMAIN = "SecondSource";

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="SecondSourceWarehouseHealth"
      displayName="Second-Source Warehouse Health"
      sourceClass="SecondSource.Data.WarehouseOrderFact"
      nullReplacement="Unknown"
      countMeasureName="OrderLines">
  <dimension name="Product" hasAll="true" allDisplayName="All Products">
    <hierarchy name="H1">
      <level name="ProductId" sourceProperty="ProductId" />
      <level name="ProductName" sourceProperty="ProductName" />
    </hierarchy>
  </dimension>
  <dimension name="Family" hasAll="true">
    <hierarchy name="H1">
      <level name="ProductFamily" sourceProperty="ProductFamily" />
    </hierarchy>
  </dimension>
  <dimension name="Status" hasAll="true">
    <hierarchy name="H1">
      <level name="OrderStatus" sourceProperty="OrderStatus" />
    </hierarchy>
  </dimension>
  <measure name="LineRevenue" sourceProperty="LineRevenueUSD" aggregate="SUM" formatString="#,##0.00" />
  <measure name="OrderQty" sourceProperty="Quantity" aggregate="SUM" />
  <measure name="LateOrderLines" sourceProperty="IsLateSalesOrder" aggregate="SUM" />
</cube>
}

}
