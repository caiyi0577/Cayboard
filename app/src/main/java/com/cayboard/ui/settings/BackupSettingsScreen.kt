package com.cayboard.ui.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.cayboard.settings.CloudBackupManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal object BackupChoices {
    fun includePersonal(context: android.content.Context): Boolean = true
    fun setIncludePersonal(context: android.content.Context, include: Boolean) = Unit
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BackupSettingsContent(onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var url by remember { mutableStateOf(CloudBackupPreferences.url(context)) }
    var username by remember { mutableStateOf(CloudBackupPreferences.username(context)) }
    var password by remember { mutableStateOf(CloudBackupPreferences.password(context)) }
    var loggedIn by remember { mutableStateOf(CloudBackupPreferences.isLoggedIn(context)) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    fun run(action: suspend () -> Result<Long>) {
        busy = true; message = null
        scope.launch {
            val result = withContext(Dispatchers.IO) { action() }
            busy = false
            message = result.fold({ "完成：${it / 1024 / 1024} MiB" }, { "失败：${it.message ?: "未知错误"}" })
        }
    }
    Scaffold(containerColor = MaterialTheme.colorScheme.surface,
        topBar = { TopAppBar(title = { Text("备份与恢复") }, navigationIcon = {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回") }
        }, colors = TopAppBarDefaults.topAppBarColors(containerColor = MaterialTheme.colorScheme.surface)) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).padding(16.dp).settingsVerticalScroll(),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            SettingsSection(title = "WebDAV 云备份") {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Icon(lucideIcon(LucideSettingIcons.CLOUD), null, tint = MaterialTheme.colorScheme.primary)
                    Text("备份设置、学习词库、布局、剪贴板和导入的模型。可从安装包重建的文件会在还原后重新准备。")
                    OutlinedTextField(url, { url = it }, Modifier.fillMaxWidth(), enabled = !loggedIn && !busy,
                        label = { Text("WebDAV 目录") }, singleLine = true)
                    OutlinedTextField(username, { username = it }, Modifier.fillMaxWidth(), enabled = !loggedIn && !busy,
                        label = { Text("WebDAV 账号") }, singleLine = true)
                    OutlinedTextField(password, { password = it }, Modifier.fillMaxWidth(), enabled = !loggedIn && !busy,
                        label = { Text("WebDAV 应用密码") }, singleLine = true,
                        visualTransformation = PasswordVisualTransformation())
                    Text("填写云盘提供的 HTTPS WebDAV 地址和应用密码。使用坚果云默认地址时，备份放在 Cayboard 文件夹。更换云盘请先退出登录。",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    if (!loggedIn) {
                        Button(onClick = {
                            busy = true; message = null
                            scope.launch {
                                val result = withContext(Dispatchers.IO) { CloudBackupManager.verifyCredentials(url, username, password) }
                                busy = false
                                if (result.isSuccess) { CloudBackupPreferences.save(context, url, username, password); loggedIn = true; message = "登录验证成功" }
                                else message = "登录失败：${result.exceptionOrNull()?.message ?: "账号或第三方应用密码错误"}"
                            }
                        }, enabled = !busy, modifier = Modifier.fillMaxWidth()) { SmallBusyContent(busy, "登录并验证") }
                    } else {
                        Text("已登录：$username", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.primary)
                        Button(onClick = { run { CloudBackupManager.backup(context, url, username, password) } }, enabled = !busy, modifier = Modifier.fillMaxWidth()) { SmallBusyContent(busy, "备份到云端") }
                        Button(onClick = { run { CloudBackupManager.restore(context, url, username, password) } }, enabled = !busy, modifier = Modifier.fillMaxWidth()) { Text("从云端还原") }
                        Button(onClick = { CloudBackupPreferences.clear(context); username = ""; password = ""; loggedIn = false; message = "已退出登录" }, enabled = !busy, modifier = Modifier.fillMaxWidth()) { Text("退出登录") }
                    }
                    message?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                }
            }
        }
    }
}

@Composable
private fun SmallBusyContent(busy: Boolean, label: String) {
    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        if (busy) { CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp); Spacer(Modifier.width(8.dp)) }
        Text(label)
    }
}

internal object CloudBackupPreferences {
    private const val PREFS = "cloud_backup"
    fun url(context: android.content.Context) = context.getSharedPreferences(PREFS, 0).getString("webdav_url", CloudBackupManager.DEFAULT_URL) ?: CloudBackupManager.DEFAULT_URL
    fun username(context: android.content.Context) = context.getSharedPreferences(PREFS, 0).let {
        CloudBackupManager.decryptCredential(context, it.getString("webdav_user", "") ?: "")
    }
    fun password(context: android.content.Context) = context.getSharedPreferences(PREFS, 0).let {
        CloudBackupManager.decryptCredential(context, it.getString("webdav_password", "") ?: "")
    }
    fun save(context: android.content.Context, url: String, user: String, password: String) = context.getSharedPreferences(PREFS, 0).edit()
        .putString("webdav_url", url)
        .putString("webdav_user", CloudBackupManager.encryptCredential(context, user))
        .putString("webdav_password", CloudBackupManager.encryptCredential(context, password)).apply()
    fun isLoggedIn(context: android.content.Context) = username(context).isNotBlank() && password(context).isNotBlank()
    fun clear(context: android.content.Context) = context.getSharedPreferences(PREFS, 0).edit().remove("webdav_user").remove("webdav_password").apply()
}

