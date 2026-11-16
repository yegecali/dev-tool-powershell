# Reglas de PSScriptAnalyzer para dev-tool (las usa "dev-tool Dev Lint" y la extension de PowerShell de VS Code).
@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # La salida de consola con colores e iconos es intencional (Write-Log / Write-Host)
        'PSAvoidUsingWriteHost',
        # dev-tool implementa su propio -DryRun en vez de -WhatIf/-Confirm
        'PSUseShouldProcessForStateChangingFunctions',
        # Nombres como Get-ToolVersions / Show-KafkaTopics son mas claros en plural
        'PSUseSingularNouns',
        # Las contrasenas vienen de archivos JSON de configuracion (keystore, H2) y no son secretos del usuario
        'PSAvoidUsingPlainTextForPassword',
        'PSAvoidUsingUsernameAndPasswordParams',
        # Los .ps1 son ASCII a proposito; no necesitan BOM
        'PSUseBOMForUnicodeEncodedFile',
        # Los bloques -Run de los comandos reciben ($p, $ctx) aunque no siempre usen ambos
        'PSReviewUnusedParameter',
        # Catch vacios intencionales: comprobaciones opcionales que no deben cortar la ejecucion
        'PSAvoidUsingEmptyCatchBlock'
    )
}
