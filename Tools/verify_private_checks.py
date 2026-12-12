#!/usr/bin/env python3
"""Read-only confirmation that the unsigned workflow passed for this exact commit."""
import json
import os
import re
import urllib.request

REPOSITORY = "camiloidarraga98/camiloymariana-ios"
REPOSITORY_ID = 1489185605
BRANCH = "release/duo-beta-3"
OWNER = "camiloidarraga98"

def validate(run, jobs, repository, sha):
    if run.get("head_sha") != sha or run.get("status") != "completed" or run.get("conclusion") != "success":
        raise ValueError("Las comprobaciones deben haber pasado para este mismo commit.")
    if run.get("path", "").split("@")[0] != ".github/workflows/ios-private-checks.yml":
        raise ValueError("El run no corresponde al workflow sin firma de esta app.")
    repo = run.get("repository", {})
    if repository != REPOSITORY or repo.get("full_name") != repository:
        raise ValueError("El resultado debe pertenecer al repositorio de Camilo y Mariana.")
    if repo.get("private") is not True:
        if (repo.get("private") is not False or repo.get("id") != REPOSITORY_ID
                or run.get("head_repository", {}).get("id") != REPOSITORY_ID
                or run.get("event") != "workflow_dispatch" or run.get("head_branch") != BRANCH
                or run.get("actor", {}).get("login") != OWNER or run.get("triggering_actor", {}).get("login") != OWNER):
            raise ValueError("La comprobación pública debe ser manual, del propietario y de esta rama.")
        required = {"Probar núcleo con mocks", "Compilar Release iOS sin firma",
                    "Ejecutar interfaz Demo en simulador aislado"}
        if not any(job.get("name") == "iOS sin firma" and job.get("conclusion") == "success"
                   and job.get("labels") == ["xcode-27"]
                   and required <= {s["name"] for s in job.get("steps", []) if s.get("conclusion") == "success"}
                   for job in jobs):
            raise ValueError("Falta la comprobación de Release o del simulador en el Mac estándar.")
    if not any(j.get("name") == "iOS sin firma" and j.get("conclusion") == "success" for j in jobs):
        raise ValueError("El job macOS debe haber terminado correctamente; un job omitido no sirve.")

def main():
    repo = os.environ["GITHUB_REPOSITORY"]
    run_id = os.environ["CM_CHECKS_RUN_ID"]
    if not re.fullmatch(r"camiloidarraga98/[A-Za-z0-9_.-]+", repo) or not run_id.isdigit():
        raise SystemExit("Repositorio o ID de ejecución inválidos.")
    def read(path):
        request = urllib.request.Request("https://api.github.com/repos/" + repo + path,
            headers={"Authorization": "Bearer " + os.environ["GH_TOKEN"], "Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28"})
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.load(response)
    validate(read("/actions/runs/" + run_id), read("/actions/runs/" + run_id + "/jobs?per_page=100")["jobs"], repo, os.environ["GITHUB_SHA"])
    print("Comprobaciones sin firma aprobadas para el mismo commit.")

if __name__ == "__main__":
    main()
