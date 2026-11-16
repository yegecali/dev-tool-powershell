# Descarga de la cadena de certificados TLS de un dominio y lectura de domains.json.

if (-not ('TlsCertFetcher' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;

public static class TlsCertFetcher
{
    // Devuelve la cadena presentada por el servidor (hoja primero). Acepta cualquier
    // certificado a proposito: el objetivo es justamente obtener los que Java no confia.
    public static X509Certificate2[] GetChain(string host, int port, int timeoutMs)
    {
        var result = new List<X509Certificate2>();
        using (var client = new TcpClient())
        {
            var ar = client.BeginConnect(host, port, null, null);
            if (!ar.AsyncWaitHandle.WaitOne(timeoutMs))
                throw new TimeoutException("Timeout conectando a " + host + ":" + port);
            client.EndConnect(ar);
            client.ReceiveTimeout = timeoutMs;
            client.SendTimeout = timeoutMs;

            RemoteCertificateValidationCallback callback = (sender, cert, chain, errors) =>
            {
                if (chain != null)
                    foreach (var element in chain.ChainElements)
                        result.Add(new X509Certificate2(element.Certificate.RawData));
                if (result.Count == 0 && cert != null)
                    result.Add(new X509Certificate2(cert.GetRawCertData()));
                return true;
            };

            using (var ssl = new SslStream(client.GetStream(), false, callback))
            {
                ssl.AuthenticateAsClient(host, null, SslProtocols.None, false);
            }
        }
        return result.ToArray();
    }
}
'@
}

# Acepta: "host", "host:puerto", "https://host:puerto/..." u objetos { host, port, alias, enabled }.
function Get-DomainList {
    param([string]$Path)
    $json = Read-JsonFile $Path
    $items = if ($json -is [array]) { $json } else { @(Get-ConfigValue $json 'domains' @()) }

    foreach ($item in $items) {
        if ($item -is [string]) {
            $text = $item.Trim()
            $alias = $null
            $enabled = $true
        }
        else {
            $text = [string](Get-ConfigValue $item 'host' '')
            $port = Get-ConfigValue $item 'port'
            if ($port) { $text = "${text}:$port" }
            $alias = Get-ConfigValue $item 'alias'
            $enabled = [bool](Get-ConfigValue $item 'enabled' $true)
        }
        if (-not $text -or -not $enabled) { continue }
        if ($text -notmatch '://') { $text = "https://$text" }
        $uri = [uri]$text
        [pscustomobject]@{
            Host  = $uri.Host
            Port  = $(if ($uri.IsDefaultPort) { 443 } else { $uri.Port })
            Alias = $(if ($alias) { $alias } else { $uri.Host })
        }
    }
}
