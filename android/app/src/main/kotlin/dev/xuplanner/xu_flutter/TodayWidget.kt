package dev.xuplanner.xu_flutter

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import java.util.Calendar
import org.json.JSONObject

class TodayWidget: AppWidgetProvider() {
    companion object {
        fun update(ctx:Context, snapshot:String) {
            ctx.getSharedPreferences("today",0).edit().putString("days",snapshot).apply()
            val mgr=AppWidgetManager.getInstance(ctx)
            val ids=mgr.getAppWidgetIds(ComponentName(ctx,TodayWidget::class.java))
            if(ids.isNotEmpty()) TodayWidget().onUpdate(ctx,mgr,ids)
        }
    }
    override fun onUpdate(ctx:Context,mgr:AppWidgetManager,ids:IntArray){
        val cal=Calendar.getInstance()
        val key=java.text.SimpleDateFormat("yyyy-MM-dd",java.util.Locale.US).format(cal.time)
        val now=cal.get(Calendar.HOUR_OF_DAY)*60+cal.get(Calendar.MINUTE)
        val value=ctx.getSharedPreferences("today",0).getString("days","{}")?:"{}"
        val day=runCatching { JSONObject(value).optJSONObject(key) }.getOrNull()
        val slots=day?.optJSONArray("slots")
        var next=if(day==null)"打开序，刷新日程" else "今天没有后续时段"
        if(slots!=null) for(i in 0 until slots.length()){
            val slot=slots.getJSONArray(i)
            if(slot.getInt(0)>now){next=slot.getString(1);break}
        }
        val v=RemoteViews(ctx.packageName,R.layout.today_card)
        v.setTextViewText(R.id.card_date,"序   ·   今天    "+(cal.get(Calendar.MONTH)+1)+"月"+cal.get(Calendar.DAY_OF_MONTH)+"日")
        v.setTextViewText(R.id.card_main,next)
        v.setTextViewText(R.id.card_task,day?.optString("tasks")?:"点此打开应用")
        val intent=Intent(ctx,MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        v.setOnClickPendingIntent(R.id.card, PendingIntent.getActivity(ctx,904,intent,PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        mgr.updateAppWidget(ids,v)
    }
}