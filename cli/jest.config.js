export default {
    transform: {'^.+\\.ts$': ['ts-jest', {tsconfig: {module: 'commonjs', moduleResolution: 'bundler', isolatedModules: true}}]},
    testEnvironment: 'node',
    testRegex: '/src/.+\\.test?\\.(ts|tsx)$',
    moduleFileExtensions: ['ts', 'tsx', 'js', 'jsx', 'json', 'node'],
    modulePathIgnorePatterns: ['html-report']
}
