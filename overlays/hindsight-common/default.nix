{
  buildPythonPackage,
  setuptools,
  requests,
}:

buildPythonPackage {
  pname = "hindsight-common";
  version = "1.0.0";
  pyproject = true;

  src = ./.;

  build-system = [ setuptools ];

  dependencies = [ requests ];
}
