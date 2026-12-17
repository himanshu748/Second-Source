/// Builds Sam's native IRIS BI dashboard ("SecondSource/Monday Sourcing") in the SCO user portal
/// from the Second-Source cubes, the SCO contest cubes and the backup plan KPI.
/// Safe to run again: it replaces its own pivots and dashboard.
Class SecondSource.BI.Dashboard Extends %RegisteredObject
{

Parameter FOLDER = "SecondSource";

Parameter DASHBOARD = "Monday Sourcing";

/// SCO ships /csp/sc with Analytics switched off, so the user portal answers "Forbidden".
/// Switch it on so the dashboard opens in the browser.
ClassMethod EnableAnalytics(app As %String = "/csp/sc") As %Status
{
    New $Namespace
    Set $Namespace="%SYS"
    Set sc=##class(Security.Applications).Get(app,.props)
    Quit:$$$ISERR(sc) sc
    Quit:+$get(props("DeepSeeEnabled")) $$$OK
    Kill props
    Set props("DeepSeeEnabled")=1
    Quit ##class(Security.Applications).Modify(app,.props)
}

ClassMethod URL() As %String
{
    Quit "/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD="_$ZConvert(..#FOLDER_"/"_..#DASHBOARD_".dashboard","O","URL")
}

ClassMethod Install() As %Status
{
    Set sc=$$$OK
    Try {
        $$$ThrowOnError(..EnableAnalytics())
        // name, cube, MDX
        Set pivots=$ListBuild(
            $ListBuild("Supplier delivery","SecondSourceSupplierReliability","SELECT {[Measures].[OnTimeCount],[Measures].[LateCount],[Measures].[OpenPastDueCount]} ON 0, NON EMPTY [Supplier].[H1].[SupplierName].Members ON 1 FROM [SecondSourceSupplierReliability]"),
            $ListBuild("Open supplier risk","SecondSourceSupplierReliability","SELECT [Measures].[OpenRiskValue] ON 0, NON EMPTY ORDER([Supplier].[H1].[SupplierName].Members,[Measures].[OpenRiskValue],BDESC) ON 1 FROM [SecondSourceSupplierReliability]"),
            $ListBuild("Inventory by expiration status","ProductInventoryCube","SELECT [Measures].[totalQuantity] ON 0, [expirationStatus].Members ON 1 FROM [ProductInventoryCube]"),
            $ListBuild("Order lines by status","SecondSourceWarehouseHealth","SELECT {[Measures].[LateOrderLines],[Measures].[LineRevenue]} ON 0, [Status].[H1].[OrderStatus].Members ON 1 FROM [SecondSourceWarehouseHealth]"),
            $ListBuild("Revenue by basket","SecondSourceWarehouseHealth","SELECT [Measures].[LineRevenue] ON 0, NON EMPTY ORDER([Product].[H1].[ProductName].Members,[Measures].[LineRevenue],BDESC) ON 1 FROM [SecondSourceWarehouseHealth]"),
            $ListBuild("Humidity risk","SecondSourceHumidityRisk","WITH MEMBER [Measures].[PeakHumidityPct] AS 'ROUND([Measures].[MaxHumidityPct],0)' SELECT {[Measures].[HighRiskHours],[Measures].[PeakHumidityPct]} ON 0, [Location].[H1].[LocationId].Members ON 1 FROM [SecondSourceHumidityRisk]")
        )
        For i=1:1:$ListLength(pivots) {
            Set spec=$List(pivots,i)
            Set full=..#FOLDER_"/"_$List(spec,1)_".pivot"
            If ##class(%DeepSee.UserLibrary.Utils).%FolderItemExists(full) {
                $$$ThrowOnError(##class(%DeepSee.UserLibrary.Utils).%DeleteFolderItem(full))
            }
            Set pivot=##class(%DeepSee.Dashboard.Pivot).%New()
            Set pivot.folderName=..#FOLDER, pivot.name=$List(spec,1), pivot.cubeName=$List(spec,2)
            Set pivot.mdx=$List(spec,3), pivot.userMDX=$List(spec,3), pivot.manualMode=1, pivot.autoExecute=1, pivot.public=1
            $$$ThrowOnError(pivot.%Save())
        }

        Set full=..#FOLDER_"/"_..#DASHBOARD_".dashboard"
        If ##class(%DeepSee.UserLibrary.Utils).%FolderItemExists(full) {
            $$$ThrowOnError(##class(%DeepSee.UserLibrary.Utils).%DeleteFolderItem(full))
        }
        Set dash=##class(%DeepSee.Dashboard.Definition).%New()
        Set dash.folderName=..#FOLDER, dash.name=..#DASHBOARD, dash.public=1
        Set dash.title="CrunchCo: who to buy from this week (snapshot 11 Dec 2026)"
        Set dash.snapTo=1, dash.snapGrid=1, dash.gridCols=12, dash.gridRows=16

        // name, title, data source, subtype, row, col, rowSpan, colSpan
        Set widgets=$ListBuild(
            $ListBuild("plan","Backup orders to place: 8,000 USD, 48 hours (Embedded Python optimizer)","SecondSourceBackupPlan.kpi","pivot",0,0,4,12),
            $ListBuild("delivery","Primary supplier deliveries: on time, late, open past due",..#FOLDER_"/Supplier delivery.pivot","barChart",4,0,4,7),
            $ListBuild("risk","Open purchase value at risk by supplier",..#FOLDER_"/Open supplier risk.pivot","pivot",4,7,4,5),
            $ListBuild("expiry","Inventory units by expiration status",..#FOLDER_"/Inventory by expiration status.pivot","pieChart",8,0,4,4),
            $ListBuild("late","Store order lines by status: late lines and revenue",..#FOLDER_"/Order lines by status.pivot","pivot",8,4,4,4),
            $ListBuild("humidity","Warehouse humidity: high-risk hours and peak",..#FOLDER_"/Humidity risk.pivot","pivot",8,8,4,4),
            $ListBuild("revenue","Revenue by gift basket",..#FOLDER_"/Revenue by basket.pivot","barChart",12,0,4,12)
        )
        For i=1:1:$ListLength(widgets) {
            Set spec=$List(widgets,i)
            Set w=##class(%DeepSee.Dashboard.Widget).%New()
            Set w.name=$List(spec,1), w.title=$List(spec,2), w.dataSource=$List(spec,3)
            Set w.type="pivot", w.subtype=$List(spec,4)
            Set w.homeRowL=$List(spec,5), w.homeColL=$List(spec,6), w.rowSpanL=$List(spec,7), w.colSpanL=$List(spec,8)
            Set w.showToolbar=1
            Do dash.widgets.Insert(w)
        }
        $$$ThrowOnError(dash.%Save())
    } Catch ex {
        Set sc=ex.AsStatus()
    }
    Quit sc
}

}
