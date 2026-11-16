# Notificaciones de escritorio con WinRT, sin modulos externos ni registro de aplicaciones.
# Si Windows no permite mostrar el toast, se ignora el error para no afectar la ejecucion.

function Show-DevToolNotification {
    param([string]$Title, [string]$Message, [switch]$Success)
    try {
        if ($env:DEVTOOL_NOTIFY -eq '0') { return }
        $manager = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $template = [Windows.UI.Notifications.ToastTemplateType, Windows.UI.Notifications, ContentType = WindowsRuntime]::ToastText02
        $xml = $manager::GetTemplateContent($template)
        $text = $xml.GetElementsByTagName('text')
        $null = $text.Item(0).AppendChild($xml.CreateTextNode($Title))
        $null = $text.Item(1).AppendChild($xml.CreateTextNode($Message))
        $toast = [Windows.UI.Notifications.ToastNotification, Windows.UI.Notifications, ContentType = WindowsRuntime]::new($xml)
        $toast.Tag = if ($Success) { 'success' } else { 'error' }
        $manager::CreateToastNotifier('Microsoft.Windows.PowerShell').Show($toast)
    }
    catch { }
}
