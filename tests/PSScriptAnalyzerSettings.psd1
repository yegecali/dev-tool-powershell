# Reglas para tests\ (las mismas del proyecto mas tres excepciones propias de Pester).
@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        'PSAvoidUsingWriteHost', 'PSUseShouldProcessForStateChangingFunctions', 'PSUseSingularNouns',
        'PSAvoidUsingPlainTextForPassword', 'PSAvoidUsingUsernameAndPasswordParams', 'PSUseBOMForUnicodeEncodedFile',
        'PSReviewUnusedParameter', 'PSAvoidUsingEmptyCatchBlock',
        # Variables de BeforeAll usadas en los It: el analizador no sigue el alcance de Pester
        'PSUseDeclaredVarsMoreThanAssignments',
        # MD5/SHA1 se usan como vectores de prueba de "dev-tool Util Hash"
        'PSAvoidUsingBrokenHashAlgorithms',
        # _Load.ps1 silencia Write-Host/Out-Host para que el reporte de Pester sea legible
        'PSAvoidOverwritingBuiltInCmdlets'
    )
}
