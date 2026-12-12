// Zabalí aplikáciu pre Mac: `node scripts/pack.js x64,arm64`
const { execSync } = require('child_process');
const archs = (process.argv[2] || 'x64,arm64').split(',');
const ignore = '--ignore=^/dist --ignore=^/out --ignore=^/stage --ignore=^/scripts --ignore=^/legacy-swift --ignore=^/\\.github --ignore=^/README';
for (const arch of archs) {
  execSync(`npx electron-packager . "WhatsApp Big Sur" --platform=darwin --arch=${arch} --out=dist --overwrite ` +
    '--app-bundle-id=sk.bigsurapps.whatsappbigsur --icon=build/icon.icns --extend-info=build/Info.extra.plist ' +
    '--app-copyright="Neoficiálny klient pre web.whatsapp.com" ' + ignore, { stdio: 'inherit' });
}
