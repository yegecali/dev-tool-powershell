"""Comandos Versions, Env, Certs, All, Status, M2Settings y Profile.

Equivalente a lib/java/JavaCommands.ps1, MavenSettings.ps1/MavenSettingsActions.ps1 (registro de
M2Settings) y ProfileUse.ps1 (registro de Profile).
"""

from devtool.core import ui
from devtool.java.certificates import invoke_cert_setup
from devtool.core.errors import UsageError
from devtool.java.env import invoke_env_setup, show_env_status
from devtool.java.select import select_tool_version
from devtool.java.versions import show_tool_versions
from devtool.java.maven_settings import (
    backup_m2_settings,
    get_m2_settings_config,
    restore_m2_settings,
    save_m2_settings_profile,
    show_m2_backups,
    show_m2_settings,
    use_m2_settings_profile,
)
from devtool.java.profiles import get_profile_use_steps, get_profiles_config, show_devtool_profiles
from devtool.core.registry import Action, Command, Param, register_command


def _java_param():
    return Param("JavaVersion", alias=["Java"], help="Version de java.versions (name, 17, 17.0.9 o ruta)")


def _maven_param():
    return Param("MavenVersion", alias=["Maven"], help="Version de maven.versions")


def _default_param():
    return Param("UseDefault", type="switch", help="No preguntar: usar la version default")


def _invoke_certs(ctx, java_version=None, use_default=False, force=False, check_only=False, jdks=None):
    if jdks is None:
        jdks = [select_tool_version(
            ctx["config"], ctx["configDir"], "java", java_version,
            no_prompt=use_default or check_only, prefer_active=check_only, allow_all=True,
        )]
        if isinstance(jdks[0], list):
            jdks = jdks[0]
    jdks = [j for j in jdks if j]
    if not jdks:
        ui.write_log("No hay versiones de Java en settings.json; se usa JAVA_HOME.", "Warn")
        return [invoke_cert_setup(ctx["config"], ctx["configDir"], ctx.get("domainsPath"), force=force, check_only=check_only)]
    failed = []
    results = []
    for jdk in jdks:
        ui.write_log("JDK {} ({}) - {}".format(jdk.name, jdk.version, jdk.home), "Step")
        try:
            r = invoke_cert_setup(ctx["config"], ctx["configDir"], ctx.get("domainsPath"), force=force, check_only=check_only, java_home=jdk.home)
            r["jdk"] = jdk.name
            results.append(r)
        except Exception as exc:
            ui.write_log(str(exc), "Error")
            failed.append("{} ({})".format(jdk.name, exc))
    if failed:
        raise Exception("Hubo errores con los JDK: {}".format("; ".join(failed)))
    return results


def _run_versions(p, ctx):
    return show_tool_versions(ctx["config"], ctx["configDir"])


def _run_env(p, ctx):
    java = select_tool_version(ctx["config"], ctx["configDir"], "java", p.get("JavaVersion"), no_prompt=bool(p.get("UseDefault")))
    maven = select_tool_version(ctx["config"], ctx["configDir"], "maven", p.get("MavenVersion"), no_prompt=bool(p.get("UseDefault")))
    return invoke_env_setup(ctx["config"], java, maven)


def _run_certs(p, ctx):
    return _invoke_certs(ctx, java_version=p.get("JavaVersion"), use_default=bool(p.get("UseDefault")), force=bool(p.get("Force")))


def _run_status(p, ctx):
    return {
        "environment": show_env_status(ctx["config"], ctx["configDir"]),
        "certificates": _invoke_certs(ctx, check_only=True),
    }


def _all_step_versions(p, ctx, state):
    if p.get("JavaVersion") and str(p.get("JavaVersion")).lower() in ("all", "todas"):
        raise UsageError("All configura un solo JAVA_HOME: usa -JavaVersion <version> (o Certs -JavaVersion all).")
    state["java"] = select_tool_version(ctx["config"], ctx["configDir"], "java", p.get("JavaVersion"), no_prompt=bool(p.get("UseDefault")))
    state["maven"] = select_tool_version(ctx["config"], ctx["configDir"], "maven", p.get("MavenVersion"), no_prompt=bool(p.get("UseDefault")))
    if state["java"]:
        ui.write_log("Java  -> {} ({})".format(state["java"].name, state["java"].home))
    if state["maven"]:
        ui.write_log("Maven -> {} ({})".format(state["maven"].name, state["maven"].home))


def _all_step_env(p, ctx, state):
    return invoke_env_setup(ctx["config"], state.get("java"), state.get("maven"))


def _all_step_certs(p, ctx, state):
    jdks = [state.get("java")] if state.get("java") else None
    return _invoke_certs(ctx, force=bool(p.get("Force")), jdks=jdks)


register_command(
    Command(
        name="Versions", help="Versiones de Java/Maven configuradas e instalaciones detectadas",
        group="Java y Maven", needs_settings=True,
        actions=[Action(name="", help="Lista las versiones (default, activa, inexistentes) y las instalaciones no configuradas", run=_run_versions)],
    )
)

register_command(
    Command(
        name="Env", help="Define JAVA_HOME, M2_HOME, MAVEN_HOME y el PATH del usuario",
        group="Java y Maven", needs_settings=True,
        actions=[Action(
            name="", help="Configura las variables con la version elegida (pregunta si hay varias, salvo -UseDefault o modo no interactivo)",
            effect="write", params=[_java_param(), _maven_param(), _default_param()],
            examples=["dev-tool Env -JavaVersion 17 -MavenVersion 3.9.9"], run=_run_env,
        )],
    )
)

register_command(
    Command(
        name="Certs", help="Instala en el cacerts los certificados de los dominios de domains.json",
        group="Java y Maven", needs_settings=True,
        actions=[Action(
            name="", help="Descarga e importa los certificados (-JavaVersion all = todos los JDK)", effect="write",
            params=[_java_param(), _default_param(), Param("Force", type="switch", help="Reimportar aunque ya existan")],
            run=_run_certs,
        )],
    )
)

register_command(
    Command(
        name="All", help="Elegir versiones + Env + Certs con el mismo JDK",
        group="Java y Maven", needs_settings=True,
        actions=[Action(
            name="", help="Prepara el entorno completo", effect="write",
            params=[_java_param(), _maven_param(), _default_param(), Param("Force", type="switch", help="Reimportar certificados aunque ya existan")],
            steps=[
                {"name": "Elegir versiones de Java/Maven", "run": _all_step_versions},
                {"name": "Variables de entorno", "run": _all_step_env},
                {"name": "Certificados (cacerts)", "run": _all_step_certs},
            ],
        )],
    )
)

register_command(
    Command(
        name="Status", help="Estado de variables, herramientas en el PATH y certificados",
        group="Java y Maven", needs_settings=True,
        actions=[Action(name="", help="No modifica nada", run=_run_status)],
    )
)

register_command(
    Command(
        name="M2Settings", help="Maven settings.xml por empresa: cambiar con backup, restaurar, guardar",
        group="Java y Maven", needs_settings=True,
        actions=[
            Action(name="List", help="settings.xml actual, perfil activo y perfiles disponibles",
                   run=lambda p, ctx: show_m2_settings(get_m2_settings_config(ctx["config"], ctx["configDir"]))),
            Action(name="Use", help="Respalda el actual y lo reemplaza por el perfil", effect="write",
                   params=[Param("Profile", required=True, alias=["Name", "SettingsProfile"], help="Nombre del perfil (archivo en maven-settings\\)")],
                   run=lambda p, ctx: use_m2_settings_profile(get_m2_settings_config(ctx["config"], ctx["configDir"]), p.get("Profile"))),
            Action(name="Backup", help="Backup manual del settings.xml actual", effect="write",
                   run=lambda p, ctx: {"backup": backup_m2_settings(get_m2_settings_config(ctx["config"], ctx["configDir"]))}),
            Action(name="Backups", help="Lista los backups (1 = el mas reciente)",
                   run=lambda p, ctx: show_m2_backups(get_m2_settings_config(ctx["config"], ctx["configDir"]))),
            Action(name="Restore", help="Restaura un backup (respalda el actual antes)", effect="write",
                   params=[Param("Backup", default="last", help="last, numero de la lista, nombre o ruta")],
                   run=lambda p, ctx: restore_m2_settings(get_m2_settings_config(ctx["config"], ctx["configDir"]), p.get("Backup") or "last")),
            Action(name="Save", help="Guarda el settings.xml actual como perfil", effect="write",
                   params=[Param("Profile", required=True, alias=["Name", "SettingsProfile"], help="Nombre del perfil nuevo"),
                           Param("Force", type="switch", help="Sobrescribir si existe")],
                   run=lambda p, ctx: save_m2_settings_profile(get_m2_settings_config(ctx["config"], ctx["configDir"]), p.get("Profile"), bool(p.get("Force")))),
        ],
    )
)

register_command(
    Command(
        name="Profile", help="Perfiles por empresa: JDK, Maven, settings.xml, proxy, variables y certificados de una vez",
        group="Java y Maven", needs_settings=True,
        actions=[
            Action(name="List", help="Perfiles definidos en profiles.json y cual esta activo",
                   run=lambda p, ctx: show_devtool_profiles(get_profiles_config(ctx["profilesConfigPath"]))),
            Action(name="Current", help="Perfil activo", run=lambda p, ctx: _run_profile_current()),
            Action(
                name="Use", help="Aplica un perfil completo (pasos: Java/Maven, settings.xml, proxy y variables, certificados)",
                effect="write",
                params=[Param("Name", required=True, alias=["Profile"], help="Nombre del perfil"),
                        Param("InstallCerts", type="switch", help="Instalar certificados aunque el perfil no lo indique")],
                examples=["dev-tool Profile Use -Name empresa-a"], steps=get_profile_use_steps(),
            ),
        ],
    )
)


def _run_profile_current():
    from devtool.java.profiles import get_devtool_state

    s = get_devtool_state()
    if s["activeProfile"]:
        ui.write_log("Perfil activo: {} (desde {})".format(s["activeProfile"], s["appliedAt"]), "Ok")
    else:
        ui.write_log("No hay perfil activo.", "Warn")
    return {"active": s["activeProfile"], "appliedAt": s["appliedAt"], "envKeys": s["envKeys"]}
