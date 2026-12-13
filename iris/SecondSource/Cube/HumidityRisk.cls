/// InterSystems IRIS Analytics Cube for Task 3: Warehouse Humidity Risk Forecast.
Class SecondSource.Cube.HumidityRisk Extends %DeepSee.CubeDefinition [ DependsOn = SecondSource.Data.HumidityReading ]
{

Parameter DOMAIN = "SecondSource";

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="SecondSourceHumidityRisk"
      displayName="Second-Source Warehouse Humidity Risk"
      sourceClass="SecondSource.Data.HumidityReading"
      nullReplacement="Unknown"
      countMeasureName="ForecastHours">
  <dimension name="Location" hasAll="true" allDisplayName="All Locations">
    <hierarchy name="H1">
      <level name="LocationId" sourceProperty="LocationId" />
    </hierarchy>
  </dimension>
  <measure name="HighRiskHours" sourceProperty="IsHighRisk" aggregate="SUM" />
  <measure name="MaxHumidityPct" sourceProperty="RelativeHumidityPct" aggregate="MAX" formatString="#,##0.0" />
</cube>
}

}
