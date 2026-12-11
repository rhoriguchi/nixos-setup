{
  buildPythonPackage,
  setuptools,
  requests,
}:

buildPythonPackage {
  pname = "hindsight-sync";
  version = "1.0.0";
  pyproject = true;

  src = ./.;

  build-system = [ setuptools ];

  dependencies = [ requests ];
}
