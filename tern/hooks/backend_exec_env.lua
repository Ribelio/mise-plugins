-- mise requires the hook; a Tern plugin puts nothing on PATH.
function PLUGIN:BackendExecEnv()
    return { env_vars = {} }
end
