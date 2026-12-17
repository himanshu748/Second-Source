/// Native IRIS BI KPI that runs the Embedded Python optimizer (8,000 USD, 48 hours)
/// and lists the recommended backup orders, one row per order.
Class SecondSource.BI.PlanKPI Extends %DeepSee.KPI
{

XData KPI [ XMLNamespace = "http://www.intersystems.com/deepsee/kpi" ]
{
<kpi xmlns="http://www.intersystems.com/deepsee/kpi" name="SecondSourceBackupPlan" displayName="Second-Source backup plan" sourceType="manual">
<property name="Units" displayName="Units ordered" columnNo="1" format="#,#"/>
<property name="Cost" displayName="Landed cost" columnNo="2" format="$#,#.00"/>
<property name="Premium" displayName="Premium over usual supplier" columnNo="3" format="$#,#.00"/>
<property name="LeadHours" displayName="Lead time (h)" columnNo="4"/>
<property name="Reliability" displayName="On-time %" columnNo="5" format="#.0"/>
</kpi>
}

Method %OnLoadKPI() As %Status
{
    Set sc=$$$OK
    Try {
        Set plan={}.%FromJSON(##class(SecondSource.Engine.Optimizer).Optimize(8000,48,0))
        Set n=0
        Set iter=plan.recommendations.%GetIterator()
        While iter.%GetNext(.key,.row) {
            Set n=n+1
            Set ..%seriesNames(n)=row.productName_" from "_row.backupSupplierName
            Set ..%data(n,"Units")=row.orderQuantity
            Set ..%data(n,"Cost")=row.totalCostUSD
            Set ..%data(n,"Premium")=row.emergencyPremiumUSD
            Set ..%data(n,"LeadHours")=row.leadTimeHours
            Set ..%data(n,"Reliability")=row.reliabilityPct
        }
        Set ..%seriesCount=n
    } Catch ex {
        Set sc=ex.AsStatus()
    }
    Quit sc
}

}
