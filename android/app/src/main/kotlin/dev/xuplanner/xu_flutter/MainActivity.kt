package dev.xuplanner.xu_flutter

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    private fun cloudSeal(value: ByteArray, seal: Boolean): ByteArray {
        val alias = "xu.dav.v1"
        val vault = java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val key = vault.getKey(alias, null) as? javax.crypto.SecretKey ?: run {
            check(seal)
            val generator = javax.crypto.KeyGenerator.getInstance("AES", "AndroidKeyStore")
            generator.init(android.security.keystore.KeyGenParameterSpec.Builder(alias,
                android.security.keystore.KeyProperties.PURPOSE_ENCRYPT or
                android.security.keystore.KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes("GCM").setEncryptionPaddings("NoPadding").setKeySize(256).build())
            generator.generateKey()
        }
        val cipher = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
        if (seal) {
            cipher.init(javax.crypto.Cipher.ENCRYPT_MODE, key)
            check(cipher.iv.size == 12)
            return cipher.iv + cipher.doFinal(value)
        }
        cipher.init(javax.crypto.Cipher.DECRYPT_MODE, key,
            javax.crypto.spec.GCMParameterSpec(128, value, 0, 12))
        return cipher.doFinal(value, 12, value.size - 12)
    }
    private var pending: MethodChannel.Result? = null
    private var mode = ""
    private var output: ByteArray? = null
    @Suppress("DEPRECATION")
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xu/backup")
            .setMethodCallHandler { call, result ->
                if(call.method=="todayWidget"){
                    try{TodayWidget.update(this,call.arguments as String);result.success(true)}
                    catch(_:Exception){result.error("widget","Widget update failed",null)}
                } else if (call.method == "seal" || call.method == "unseal") {
                    try { result.success(cloudSeal(call.arguments as ByteArray, call.method == "seal")) }
                    catch (_: Exception) { result.error("vault", "Local key unavailable", null) }
                } else if (call.method.startsWith("alert")) {
                    try {
                        val ctx=this@MainActivity
                        when(call.method) {
                            "alerts" -> {
                                AlertReceiver.replace(ctx, call.arguments as List<*>)
                                result.success(true)
                            }
                            "alertStatus" -> result.success(listOf(AlertReceiver.allowed(ctx),AlertReceiver.precise(ctx)))
                            "alertTest" -> result.success(AlertReceiver.show(ctx,0,"序 · 测试提醒","本机通知已送达"))
                            "alertPermission" -> {
                                if(android.os.Build.VERSION.SDK_INT>=33) requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"),812)
                                result.success(true)
                            }
                            "alertSettings","alertExact" -> {
                                val action=if(call.method=="alertExact"&&android.os.Build.VERSION.SDK_INT>=31)
                                    "android.settings.REQUEST_SCHEDULE_EXACT_ALARM" else "android.settings.APPLICATION_DETAILS_SETTINGS"
                                startActivity(Intent(action,Uri.parse("package:$packageName")))
                                result.success(true)
                            }
                            else -> result.notImplemented()
                        }
                    } catch(e:Exception) { result.error("notices","Reminder setup failed",null) }
                }else if (call.method.startsWith("resource")) {
                    val url = when(call.method){
                        "resource0" -> "https://www.icourse163.org/"
                        "resource1" -> "https://learnenglish.britishcouncil.org/free-resources/listening"
                        "resource2" -> "https://ocw.mit.edu/"
                        "resource3" -> "https://www.gutenberg.org/"
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    try{
                        startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(url)))
                        result.success(true)
                    }catch(e:Exception){ result.success(false) }
                }else if (call.method == "dir") result.success(filesDir.absolutePath)
                else if (pending != null) result.error("busy", "busy", null)
                else {
                    val action = when(call.method) {
                        "attachment","pdf", "open", "markdown" -> Intent.ACTION_OPEN_DOCUMENT
                        "saveAttachment","save","selection","saveMd","exchange" -> Intent.ACTION_CREATE_DOCUMENT
                        "folder" -> Intent.ACTION_OPEN_DOCUMENT_TREE
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    mode = call.method
                    output = if(mode=="saveAttachment")call.argument<ByteArray>("bytes") else call.arguments as? ByteArray
                    pending = result
                    try {
                        startActivityForResult(Intent(action).apply {
                            if(mode != "folder") {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = when(mode) { "saveMd" -> "text/markdown"; "save","selection","exchange" -> "application/json"; "pdf" -> "application/pdf"; else -> "*/*" }
                                if(action==Intent.ACTION_CREATE_DOCUMENT) putExtra(Intent.EXTRA_TITLE,when(mode){"saveMd" -> "Xu-tasks.md"; "selection" -> "Xu-tasks.json"; else -> "Xu-04.json"})
                                if(mode=="exchange")putExtra(Intent.EXTRA_TITLE,"Xu-Android-"+java.text.SimpleDateFormat("yyyyMMdd-HHmmss",java.util.Locale.US).format(java.util.Date())+".json")
                                if(mode=="saveAttachment")putExtra(Intent.EXTRA_TITLE,call.argument<String>("name"))
                                if(mode=="attachment")putExtra(Intent.EXTRA_MIME_TYPES,arrayOf("image/jpeg","image/png","application/pdf"))
                                if(mode=="markdown") putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true)
                            }
                        },3701)
                    } catch(e:Exception){
                        pending=null
                        output=null
                        result.error("open","Picker unavailable",null)
                    }
                }
            }
    }
    private fun bytes(uri:Uri,limit:Int):ByteArray {
        require(uri.scheme=="content")
        return requireNotNull(contentResolver.openInputStream(uri)).use { stream ->
            val buffer=ByteArray(65536)
            val out=ByteArrayOutputStream()
            while(true){
                val n=stream.read(buffer)
                if(n<0)break
                require(out.size()+n<=limit)
                out.write(buffer,0,n)
            }
            out.toByteArray()
        }
    }
    private fun name(uri:Uri):String = contentResolver.query(uri,arrayOf(Document.COLUMN_DISPLAY_NAME),null,null,null)?.use {
        if(it.moveToFirst())it.getString(0) else null
    } ?: "未命名"
    private fun collect(intent:Intent,tree:Boolean):List<Map<String,Any>>{
        val files=mutableListOf<Map<String,Any>>()
        var left=5*1024*1024
        fun add(uri:Uri,path:List<String>) {
            val filename=path.last().lowercase()
            if(filename.startsWith(".")||!(filename.endsWith(".md")||filename.endsWith(".markdown")))return
            require(files.size<500)
            val content=bytes(uri,left)
            left-=content.size
            files.add(mapOf("parts" to path,"bytes" to content))
        }
        if(tree){
            val root=requireNotNull(intent.data)
            val visited=mutableSetOf<String>()
            fun visit(id:String,parts:List<String>){
                require(parts.size<=48 && visited.size<5000)
                if(!visited.add(id))return
                val children=DocumentsContract.buildChildDocumentsUriUsingTree(root,id)
                val projection=arrayOf(Document.COLUMN_DOCUMENT_ID,Document.COLUMN_DISPLAY_NAME,Document.COLUMN_MIME_TYPE)
                requireNotNull(contentResolver.query(children,projection,null,null,null)).use { cursor ->
                    while(cursor.moveToNext()){
                        val child=cursor.getString(0)
                        val title=cursor.getString(1)?:continue
                        if(title.startsWith("."))continue
                        val path=parts+title
                        if(cursor.getString(2)==Document.MIME_TYPE_DIR)visit(child,path)
                        else add(DocumentsContract.buildDocumentUriUsingTree(root,child),path)
                    }
                }
            }
            val id=DocumentsContract.getTreeDocumentId(root)
            visit(id,listOf(name(DocumentsContract.buildDocumentUriUsingTree(root,id))))
        }else{
            val clip=intent.clipData
            val uris=if(clip!=null)(0 until clip.itemCount).map{clip.getItemAt(it).uri} else listOfNotNull(intent.data)
            for(uri in uris)add(uri,listOf(name(uri)))
        }
        return files
    }
    @Deprecated("Android activity result")
    override fun onActivityResult(requestCode:Int,resultCode:Int,data:Intent?){
        super.onActivityResult(requestCode,resultCode,data)
        if(requestCode!=3701)return
        val result=pending?:return
        val op=mode
        val content=output
        pending=null
        output=null
        if(resultCode!=RESULT_OK||data==null)return result.success(null)
        Thread {
            try {
                val response:Any=when(op){
                    "saveAttachment","save","selection","saveMd","exchange" -> {
                        val uri=requireNotNull(data.data)
                        require(uri.scheme=="content")
                        requireNotNull(contentResolver.openOutputStream(uri,"wt")).use{it.write(requireNotNull(content))}
                        true
                    }
                    "open" -> bytes(requireNotNull(data.data),96000000)
                    "attachment" -> requireNotNull(data.data).let { mapOf("name" to name(it),"bytes" to bytes(it,2097152)) }
                    "pdf" -> bytes(requireNotNull(data.data),2097152)
                    else -> collect(data,op=="folder")
                }
                runOnUiThread{result.success(response)}
            }catch(e:Exception){
                runOnUiThread{result.error("io","Choose accessible files within size limits",null)}
            }
        }.start()
    }
}
