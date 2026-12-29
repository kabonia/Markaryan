"""Видна ли сборка в TestFlight: python3 seen.py <номер>. Имён и почты тестировщиков не печатает — только состояния и счёт."""
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("verdict", "asc-verdict.py"); v = importlib.util.module_from_spec(spec); spec.loader.exec_module(v)
n = sys.argv[1]
app = v.get("apps?filter[bundleId]=" + os.environ["BUNDLE_ID"])[0]["id"]
builds = v.get(f"builds?filter[app]={app}&filter[version]={n}&limit=5")
if not builds: print(f"::notice title=Сборка {n}::в списке TestFlight её пока нет"); sys.exit()
b = builds[0]; a = b["attributes"]
d = v.get(f"builds/{b['id']}/buildBetaDetail")["attributes"]
groups = v.get(f"apps/{app}/betaGroups?limit=50")
inside = [g for g in groups if g["attributes"].get("isInternalGroup")]
auto = [g for g in inside if g["attributes"].get("hasAccessToAllBuilds")]
print(f"::notice title=Сборка {n}::обработка {a.get('processingState')}, для своих {d.get('internalBuildState')}, для внешних {d.get('externalBuildState')}, просрочена {a.get('expired')}; своих групп {len(inside)}, из них получают все сборки сами {len(auto)}")
