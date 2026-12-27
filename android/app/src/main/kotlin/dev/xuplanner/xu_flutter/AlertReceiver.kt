package dev.xuplanner.xu_flutter

import android.app.*
import android.content.*
import android.os.Build
import org.json.JSONArray

class AlertReceiver : BroadcastReceiver() {
    override fun onReceive(context:Context, intent:Intent) {
        drain(context)
    }

    companion object {
        private const val CHANNEL = "planner_v1"
        private fun prefs(c:Context)=c.getSharedPreferences("xu_reminders",Context.MODE_PRIVATE)
        private fun alarms(c:Context)=c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        private fun target(c:Context)=PendingIntent.getBroadcast(c,80,Intent(c,AlertReceiver::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        private fun manager(c:Context)=c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        fun allowed(c:Context):Boolean {
            val m=manager(c)
            if(!m.areNotificationsEnabled())return false
            return Build.VERSION.SDK_INT<26 || m.getNotificationChannel(CHANNEL)?.importance!=NotificationManager.IMPORTANCE_NONE
        }
        fun precise(c:Context)=Build.VERSION.SDK_INT<31 || alarms(c).canScheduleExactAlarms()
        private fun channel(c:Context) {
            if(Build.VERSION.SDK_INT>=26)manager(c).createNotificationChannel(
                NotificationChannel(CHANNEL,"日程与专注",NotificationManager.IMPORTANCE_HIGH))
        }
        @Suppress("DEPRECATION")
        fun show(c:Context,id:Int,title:String,body:String):Boolean {
            channel(c)
            if(!allowed(c))return false
            val tap=PendingIntent.getActivity(c,0,Intent(c, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val b=if(Build.VERSION.SDK_INT>=26) Notification.Builder(c,CHANNEL) else Notification.Builder(c)
            val note=b.setSmallIcon(R.drawable.alert_mark).setContentIntent(tap)
                .setContentTitle(title).setContentText(body).setStyle(Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true).setVisibility(Notification.VISIBILITY_PRIVATE)
                .setCategory(Notification.CATEGORY_REMINDER).setPriority(Notification.PRIORITY_HIGH).build()
            return try { manager(c).notify(id,note); true }catch(_:SecurityException){ false }
        }
        fun replace(c:Context,args:List<*>) {
            val enabled=args.first()==true
            val list=JSONArray()
            if(enabled){
                channel(c)
                for(i in 1 until args.size) list.put(JSONArray(args[i] as List<*>))
            }
            check(prefs(c).edit().putString("queue",list.toString()).commit())
            if(!enabled)manager(c).cancelAll()
            drain(c)
        }
        // Persist the queue before arming just the next alarm. Reboot and updates
        // can rebuild that alarm without starting the Flutter activity.
        private fun drain(c:Context) {
            val now=System.currentTimeMillis()
            val rows=JSONArray(prefs(c).getString("queue","[]")?:"[]")
            val pending=JSONArray()
            for(i in 0 until rows.length()){
                val row=rows.getJSONArray(i)
                val due=row.getLong(0)
                if(due>now)pending.put(row)
                else if(now-due<900000L)show(c,due.hashCode(),row.getString(1),row.getString(2))
            }
            if(rows.length()!=pending.length())prefs(c).edit().putString("queue",pending.toString()).commit()
            val alarm=alarms(c)
            val pi=target(c)
            if(pending.length()==0){alarm.cancel(pi);return}
            val due=pending.getJSONArray(0).getLong(0)
            if(precise(c)){
                try {
                    alarm.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,due,pi)
                    return
                } catch(_:SecurityException) { /* Permission changed. */ }
            }
            alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,due,pi)
        }
    }
}
